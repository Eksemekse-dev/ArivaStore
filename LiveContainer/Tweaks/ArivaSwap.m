//
//  ArivaSwap.m
//  Eksperymentalny „swap na dysk” dla aplikacji uruchamianych w LiveContainerze.
//
//  iOS nie ma pliku wymiany, a po przekroczeniu limitu pamięci zabija proces. Gdy zużycie pamięci
//  (phys_footprint) przekroczy ustalony próg, duże alokacje (malloc/calloc/valloc oraz anonimowe mmap)
//  trafiają do odłączonych plików na dysku (mmap MAP_SHARED). Strony takich plików system może zapisać
//  na dysk i zwolnić z pamięci, a nie wlicza ich do limitu, który zabija aplikację.
//
//  Ograniczenia: nie obejmuje vm_allocate ani pamięci przydzielonej przed przekroczeniem progu,
//  a intensywne używanie takich stron jest wolniejsze.
//
#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <os/lock.h>
#import <sys/mman.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import "../../litehook/src/litehook.h"
#import "Tweaks.h"

#define ARIVA_SWAP_SLOTS 8192
#define ARIVA_PAGE 16384

typedef struct { void *ptr; size_t len; } SwapEntry;

static SwapEntry swapTable[ARIVA_SWAP_SLOTS];   // ptr == NULL: wolne, ptr == (void *)1: po usunięciu
static os_unfair_lock swapLock = OS_UNFAIR_LOCK_INIT;
static uint64_t swapLimitBytes = 0;
static size_t swapMinBytes = 4u << 20;
static char swapDir[1024];
static volatile uint32_t swapCounter = 0;
static malloc_zone_t swapZone;
static malloc_introspection_t swapIntrospection;

static void *(*orig_mmap)(void *, size_t, int, int, int, off_t);

static inline size_t slotFor(void *ptr) { return ((uintptr_t)ptr >> 14) % ARIVA_SWAP_SLOTS; }

static BOOL tableInsert(void *ptr, size_t len) {
    BOOL ok = NO;
    os_unfair_lock_lock(&swapLock);
    size_t i = slotFor(ptr);
    for (size_t n = 0; n < ARIVA_SWAP_SLOTS; n++, i = (i + 1) % ARIVA_SWAP_SLOTS) {
        if (swapTable[i].ptr == NULL || swapTable[i].ptr == (void *)1) {
            swapTable[i].ptr = ptr;
            swapTable[i].len = len;
            ok = YES;
            break;
        }
    }
    os_unfair_lock_unlock(&swapLock);
    return ok;
}

// remove: usuwa wpis; zwraca długość lub 0, gdy wskaźnik nie jest nasz.
static size_t tableFind(void *ptr, BOOL remove) {
    if (((uintptr_t)ptr & (ARIVA_PAGE - 1)) != 0) return 0;
    size_t found = 0;
    os_unfair_lock_lock(&swapLock);
    size_t i = slotFor(ptr);
    for (size_t n = 0; n < ARIVA_SWAP_SLOTS; n++, i = (i + 1) % ARIVA_SWAP_SLOTS) {
        if (swapTable[i].ptr == NULL) break;
        if (swapTable[i].ptr == ptr) {
            found = swapTable[i].len;
            if (remove) swapTable[i].ptr = (void *)1;
            break;
        }
    }
    os_unfair_lock_unlock(&swapLock);
    return found;
}

static uint64_t currentFootprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return info.phys_footprint;
}

static BOOL shouldSpill(size_t size) {
    return size >= swapMinBytes && currentFootprint() >= swapLimitBytes;
}

// Plik tymczasowy, od razu odłączony od katalogu: znika, gdy zniknie ostatnie mapowanie.
static void *fileBackedMap(void *hint, size_t len, int prot, int flags) {
    uint32_t id = __sync_add_and_fetch(&swapCounter, 1);
    char path[1100];
    snprintf(path, sizeof(path), "%s/%d-%u", swapDir, getpid(), id);
    int fd = open(path, O_RDWR | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return MAP_FAILED;
    unlink(path);
    if (ftruncate(fd, (off_t)len) != 0) { close(fd); return MAP_FAILED; }
    int mapFlags = MAP_SHARED | (flags & MAP_FIXED);
    void *p = orig_mmap(hint, len, prot, mapFlags, fd, 0);
    close(fd);
    return p;
}

static void *spillAlloc(size_t size) {
    size_t len = (size + ARIVA_PAGE - 1) & ~(size_t)(ARIVA_PAGE - 1);
    void *p = fileBackedMap(NULL, len, PROT_READ | PROT_WRITE, 0);
    if (p == MAP_FAILED) return NULL;
    if (!tableInsert(p, len)) { munmap(p, len); return NULL; }
    return p;
}

// --- strefa malloc: dzięki niej free() i realloc() same trafiają do naszych wskaźników ---

static size_t zone_size(malloc_zone_t *z, const void *ptr) { return tableFind((void *)ptr, NO); }
static void *zone_malloc(malloc_zone_t *z, size_t size) { return spillAlloc(size); }
static void *zone_calloc(malloc_zone_t *z, size_t n, size_t size) { return spillAlloc(n * size); }
static void *zone_valloc(malloc_zone_t *z, size_t size) { return spillAlloc(size); }
static void zone_free(malloc_zone_t *z, void *ptr) {
    size_t len = tableFind(ptr, YES);
    if (len) munmap(ptr, len);
}
static void *zone_realloc(malloc_zone_t *z, void *ptr, size_t size) {
    if (!ptr) return spillAlloc(size);
    size_t old = tableFind(ptr, NO);
    if (size == 0) { zone_free(z, ptr); return NULL; }
    void *n = spillAlloc(size);
    if (!n) return NULL;
    memcpy(n, ptr, old < size ? old : size);
    zone_free(z, ptr);
    return n;
}
static void zone_destroy(malloc_zone_t *z) {}

// --- przechwycone funkcje ---

static void *hook_malloc(size_t size) {
    if (shouldSpill(size)) { void *p = spillAlloc(size); if (p) return p; }
    return malloc_zone_malloc(malloc_default_zone(), size);
}
static void *hook_calloc(size_t n, size_t size) {
    size_t total;
    if (!__builtin_mul_overflow(n, size, &total) && shouldSpill(total)) { void *p = spillAlloc(total); if (p) return p; }
    return malloc_zone_calloc(malloc_default_zone(), n, size);
}
static void *hook_valloc(size_t size) {
    if (shouldSpill(size)) { void *p = spillAlloc(size); if (p) return p; }
    return malloc_zone_valloc(malloc_default_zone(), size);
}
static void *hook_mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off) {
    BOOL plain = (flags & MAP_ANON) && fd == -1 && !(flags & MAP_JIT) && (prot & PROT_EXEC) == 0
              && prot != PROT_NONE && (flags & MAP_SHARED) == 0 && len >= swapMinBytes;
    if (plain && currentFootprint() >= swapLimitBytes) {
        void *p = fileBackedMap(addr, len, prot, flags);
        if (p != MAP_FAILED) return p;
    }
    return orig_mmap(addr, len, prot, flags, fd, off);
}

// allowMmap = NO przy włączonym JIT: silniki JIT mapują pamięć anonimowo, a potem nadają jej PROT_EXEC;
// mapowanie pliku z uprawnieniem wykonywania zabiłoby proces (brak podpisu kodu), więc mmap zostaje nietknięty.
void ArivaSwapInit(uint64_t limitMB, BOOL allowMmap) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        swapLimitBytes = limitMB * 1024ull * 1024ull;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ariva-swap"];
        [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        strlcpy(swapDir, dir.fileSystemRepresentation, sizeof(swapDir));

        swapZone.size = zone_size;
        swapZone.malloc = zone_malloc;
        swapZone.calloc = zone_calloc;
        swapZone.valloc = zone_valloc;
        swapZone.free = zone_free;
        swapZone.realloc = zone_realloc;
        swapZone.destroy = zone_destroy;
        swapZone.zone_name = "ArivaSwap";
        swapZone.version = 8;
        swapZone.introspect = &swapIntrospection;
        malloc_zone_register(&swapZone);

        orig_mmap = mmap; // wskaźnik pobrany przed podmianą, więc wskazuje prawdziwą funkcję
        litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, malloc, hook_malloc, nil);
        litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, calloc, hook_calloc, nil);
        litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, valloc, hook_valloc, nil);
        if (allowMmap) litehook_rebind_symbol(LITEHOOK_REBIND_GLOBAL, mmap, hook_mmap, nil);
    });
}
