//! Dopisuje `LC_LOAD_DYLIB` do pliku Mach-O, bez zmiany jego rozmiaru.

use std::{fs, ops::Range, path::Path, path::PathBuf};

const MH_MAGIC_64: u32 = 0xfeed_facf;
const FAT_MAGIC: u32 = 0xcafe_babe;
const MH_EXECUTE: u32 = 2;
const MH_DYLIB: u32 = 6;
const MH_PIE: u32 = 0x0020_0000;
const MH_NO_REEXPORTED_DYLIBS: u32 = 0x0010_0000;
const LC_ID_DYLIB: u32 = 0xd;
const LC_LOAD_DYLINKER: u32 = 0xe;
const LC_REEXPORT_DYLIB: u32 = 0x8000_001f;
const LC_RPATH: u32 = 0x8000_001c;
const LC_MAIN: u32 = 0x8000_0028;
const CPU_ARM64: u32 = 0x0100_000c;
const LC_SEGMENT_64: u32 = 0x19;
const LC_LOAD_DYLIB: u32 = 0xc;
const LC_LOAD_WEAK_DYLIB: u32 = 0x8000_0018;
const LC_ENCRYPTION_INFO_64: u32 = 0x2c;
const HEADER: usize = 32;

const BROKEN: &str = "Uszkodzony lub nieobsługiwany plik Mach-O";

fn le(data: &[u8], at: usize) -> Result<u32, String> {
    let bytes = data.get(at..at + 4).ok_or(BROKEN)?;
    Ok(u32::from_le_bytes(bytes.try_into().map_err(|_| BROKEN)?))
}

fn be(data: &[u8], at: usize) -> Result<u32, String> {
    le(data, at).map(u32::swap_bytes)
}

fn put(data: &mut [u8], at: usize, value: u32) {
    data[at..at + 4].copy_from_slice(&value.to_le_bytes());
}

/// Zakresy poszczególnych architektur w pliku (zwykłym lub „fat”).
fn slices(data: &[u8]) -> Result<Vec<Range<usize>>, String> {
    if be(data, 0)? != FAT_MAGIC {
        return Ok(vec![Range { start: 0, end: data.len() }]);
    }
    (0..be(data, 4)? as usize)
        .map(|i| {
            let entry = 8 + i * 20;
            let start = be(data, entry + 8)? as usize;
            let end = start + be(data, entry + 12)? as usize;
            if end > data.len() {
                return Err(BROKEN.to_string());
            }
            Ok(start..end)
        })
        .collect()
}

/// (typ, pozycja, rozmiar) każdego polecenia ładowania.
fn commands(slice: &[u8]) -> Result<Vec<(u32, usize, usize)>, String> {
    if le(slice, 0)? != MH_MAGIC_64 {
        return Err(BROKEN.into());
    }
    let mut at = HEADER;
    let mut list = Vec::new();
    for _ in 0..le(slice, 16)? {
        let size = le(slice, at + 4)? as usize;
        if size < 8 || at + size > slice.len() {
            return Err(BROKEN.into());
        }
        list.push((le(slice, at)?, at, size));
        at += size;
    }
    Ok(list)
}

fn dylib_name(slice: &[u8], at: usize, size: usize) -> Result<String, String> {
    let offset = le(slice, at + 8)? as usize;
    let raw = slice.get(at + offset..at + size).ok_or(BROKEN)?;
    let end = raw.iter().position(|&b| b == 0).unwrap_or(raw.len());
    Ok(String::from_utf8_lossy(&raw[..end]).into_owned())
}

fn inject_slice(slice: &mut [u8], path: &str) -> Result<(), String> {
    let list = commands(slice)?;
    // Pierwszy bajt danych za nagłówkami wyznacza wolne miejsce.
    let mut limit = slice.len();
    for &(kind, at, size) in &list {
        match kind {
            LC_ENCRYPTION_INFO_64 if le(slice, at + 16)? != 0 => {
                return Err("Aplikacja jest zaszyfrowana (prosto z App Store). Potrzebny jest odszyfrowany IPA.".into());
            }
            LC_LOAD_DYLIB | LC_LOAD_WEAK_DYLIB if dylib_name(slice, at, size)? == path => {
                return Ok(());
            }
            LC_SEGMENT_64 => {
                for section in 0..le(slice, at + 64)? as usize {
                    let offset = le(slice, at + 72 + section * 80 + 48)? as usize;
                    if offset != 0 {
                        limit = limit.min(offset);
                    }
                }
            }
            _ => {}
        }
    }

    let size = (24 + path.len() + 1).next_multiple_of(8);
    let used = le(slice, 20)? as usize;
    let start = HEADER + used;
    if start + size > limit || slice.get(start..start + size).ok_or(BROKEN)?.iter().any(|&b| b != 0)
    {
        return Err("W pliku wykonywalnym nie ma miejsca na kolejny dylib".into());
    }

    put(slice, start, LC_LOAD_DYLIB);
    put(slice, start + 4, size as u32);
    put(slice, start + 8, 24);
    put(slice, start + 12, 2);
    put(slice, start + 16, 0x1_0000);
    put(slice, start + 20, 0x1_0000);
    slice[start + 24..start + 24 + path.len()].copy_from_slice(path.as_bytes());
    let count = le(slice, 16)?;
    put(slice, 16, count + 1);
    put(slice, 20, (used + size) as u32);
    Ok(())
}

pub fn inject(data: &mut [u8], path: &str) -> Result<(), String> {
    for range in slices(data)? {
        inject_slice(&mut data[range], path)?;
    }
    Ok(())
}

/// Sprawdza, czy to dylib arm64, i zwraca biblioteki, od których zależy.
fn dependencies(data: &[u8]) -> Result<Vec<String>, String> {
    for range in slices(data)? {
        let slice = &data[range];
        if le(slice, 0)? != MH_MAGIC_64 || le(slice, 4)? != CPU_ARM64 {
            continue;
        }
        if le(slice, 12)? != MH_DYLIB {
            break;
        }
        return commands(slice)?
            .into_iter()
            .filter(|c| c.0 == LC_LOAD_DYLIB)
            .map(|(_, at, size)| dylib_name(slice, at, size))
            .collect();
    }
    Err("To nie jest biblioteka dylib dla arm64".into())
}

/// Czy zależność będzie dostępna na telefonie bez jailbreaka.
fn available(app: &Path, dependency: &str, injected: &[String]) -> bool {
    if dependency.starts_with("/usr/lib/") || dependency.starts_with("/System/") {
        return true;
    }
    if injected.iter().any(|n| dependency.ends_with(&format!("/{n}"))) {
        return true;
    }
    ["@rpath/", "@executable_path/Frameworks/", "@loader_path/"]
        .iter()
        .filter_map(|prefix| dependency.strip_prefix(prefix))
        .any(|rest| app.join("Frameworks").join(rest).exists())
}

pub fn inject_all(app: &Path, executable: &Path, dylibs: &[PathBuf]) -> Result<(), String> {
    let frameworks = app.join("Frameworks");
    fs::create_dir_all(&frameworks).map_err(|e| e.to_string())?;
    let names: Vec<String> = dylibs
        .iter()
        .filter_map(|p| Some(p.file_name()?.to_str()?.to_string()))
        .filter(|n| n.ends_with(".dylib"))
        .collect();
    if names.len() != dylibs.len() {
        return Err("Obsługiwane są tylko pliki .dylib".into());
    }

    let mut binary = fs::read(executable).map_err(|e| e.to_string())?;
    for (source, name) in dylibs.iter().zip(&names) {
        let data = fs::read(source).map_err(|e| format!("{name}: {e}"))?;
        let needed = dependencies(&data).map_err(|e| format!("{name}: {e}"))?;
        // Własny install name biblioteki to LC_ID_DYLIB, więc nie ma go na liście.
        if let Some(missing) = needed.iter().find(|d| !available(app, d, &names)) {
            return Err(format!(
                "{name} wymaga {missing}, czego nie ma w aplikacji. Tweaki pod jailbreak zwykle nie zadziałają."
            ));
        }
        let target = frameworks.join(name);
        if target.exists() {
            return Err(format!("Aplikacja ma już plik Frameworks/{name}"));
        }
        fs::write(target, data).map_err(|e| e.to_string())?;
        inject(&mut binary, &format!("@executable_path/Frameworks/{name}"))?;
    }
    fs::write(executable, binary).map_err(|e| e.to_string())
}


fn le64(data: &[u8], at: usize) -> Result<u64, String> {
    let bytes = data.get(at..at + 8).ok_or(BROKEN)?;
    Ok(u64::from_le_bytes(bytes.try_into().map_err(|_| BROKEN)?))
}

/// Zamienia `@executable_path` na `@loader_path` w LC_RPATH / LC_LOAD_DYLIB bez zmiany rozmiaru komendy.
fn rewrite_exec_path_to_loader_path(slice: &mut [u8], at: usize, size: usize) -> Result<(), String> {
    let str_offset = le(slice, at + 8)? as usize;
    if str_offset >= size || at + size > slice.len() {
        return Ok(());
    }
    let field = &mut slice[at + str_offset..at + size];
    let end = field.iter().position(|&b| b == 0).unwrap_or(field.len());
    const EXEC_PREFIX: &[u8] = b"@executable_path";
    const LOADER_PREFIX: &[u8] = b"@loader_path";
    if end >= EXEC_PREFIX.len() && &field[..EXEC_PREFIX.len()] == EXEC_PREFIX {
        let rest_len = end - EXEC_PREFIX.len();
        field[..LOADER_PREFIX.len()].copy_from_slice(LOADER_PREFIX);
        field.copy_within(EXEC_PREFIX.len()..end, LOADER_PREFIX.len());
        field[LOADER_PREFIX.len() + rest_len..].fill(0);
    }
    Ok(())
}

fn convert_slice_to_dylib(slice: &mut [u8], install_name: &str) -> Result<Option<u64>, String> {
    if le(slice, 0)? != MH_MAGIC_64 {
        return Err(BROKEN.into());
    }
    if le(slice, 4)? != CPU_ARM64 {
        return Ok(None);
    }
    if le(slice, 12)? == MH_EXECUTE {
        put(slice, 12, MH_DYLIB);
    }
    let flags = le(slice, 24)?;
    put(slice, 24, (flags & !MH_PIE) | MH_NO_REEXPORTED_DYLIBS);

    let mut entry_offset: Option<u64> = None;
    let mut main_cmd: Option<(usize, usize)> = None;
    let mut dylinker_cmd: Option<(usize, usize)> = None;
    let mut has_id_dylib = false;
    let mut limit = slice.len();

    for (kind, at, size) in commands(slice)? {
        if kind == LC_SEGMENT_64 {
            if slice.get(at + 8..at + 18) == Some(b"__PAGEZERO") {
                slice[at + 8..at + 24].copy_from_slice(b"__ARIVAPZ\0\0\0\0\0\0\0");
                // Zachowujemy wyrównanie przestrzeni adresowej jak w LiveContainer (0xFFFFC000 / 0x4000)
                slice[at + 24..at + 32].copy_from_slice(&0xFFFF_C000u64.to_le_bytes());
                slice[at + 32..at + 40].copy_from_slice(&0x4000u64.to_le_bytes());
                slice[at + 40..at + 56].fill(0);
            }
            for section in 0..le(slice, at + 64)? as usize {
                if let Some(off_pos) = at.checked_add(72 + section * 80 + 48) {
                    if off_pos + 4 <= slice.len() {
                        let offset = le(slice, off_pos)? as usize;
                        if offset != 0 {
                            limit = limit.min(offset);
                        }
                    }
                }
            }
        } else if kind == LC_MAIN {
            entry_offset = Some(le64(slice, at + 8)?);
            main_cmd = Some((at, size));
        } else if kind == LC_ID_DYLIB {
            has_id_dylib = true;
        } else if kind == LC_LOAD_DYLINKER {
            dylinker_cmd = Some((at, size));
        } else if matches!(
            kind,
            LC_RPATH | LC_LOAD_DYLIB | LC_LOAD_WEAK_DYLIB | LC_REEXPORT_DYLIB
        ) {
            rewrite_exec_path_to_loader_path(slice, at, size)?;
        }
    }

    if let Some((at, size)) = main_cmd {
        let count = le(slice, 16)?;
        let used = le(slice, 20)? as usize;
        let end = HEADER + used;
        if at + size <= end && end <= slice.len() {
            slice.copy_within(at + size..end, at);
            slice[end - size..end].fill(0);
            put(slice, 16, count.saturating_sub(1));
            put(slice, 20, used.saturating_sub(size) as u32);
        }
    }

    if !has_id_dylib {
        let candidate_full = format!("@rpath/{install_name}");
        let used = le(slice, 20)? as usize;
        let start = HEADER + used;
        let chosen = [candidate_full.as_str(), install_name, "App"]
            .into_iter()
            .find(|name| {
                let sz = (24 + name.len() + 1).next_multiple_of(8);
                start + sz <= limit
                    && slice
                        .get(start..start + sz)
                        .is_some_and(|b| b.iter().all(|&x| x == 0))
            });
        if let Some(name) = chosen {
            let sz = (24 + name.len() + 1).next_multiple_of(8);
            put(slice, start, LC_ID_DYLIB);
            put(slice, start + 4, sz as u32);
            put(slice, start + 8, 24);
            put(slice, start + 12, 0);
            put(slice, start + 16, 0x1_0000);
            put(slice, start + 20, 0x1_0000);
            slice[start + 24..start + 24 + name.len()].copy_from_slice(name.as_bytes());
            let count = le(slice, 16)?;
            put(slice, 16, count + 1);
            put(slice, 20, (used + sz) as u32);
        } else if let Some((dl_at, dl_size)) = dylinker_cmd {
            if dl_size >= 26 {
                let max_name = dl_size - 24 - 1;
                let short_name = &install_name.as_bytes()[..install_name.len().min(max_name)];
                put(slice, dl_at, LC_ID_DYLIB);
                put(slice, dl_at + 8, 24);
                put(slice, dl_at + 12, 2);
                put(slice, dl_at + 16, 0x1_0000);
                put(slice, dl_at + 20, 0x1_0000);
                slice[dl_at + 24..dl_at + dl_size].fill(0);
                slice[dl_at + 24..dl_at + 24 + short_name.len()].copy_from_slice(short_name);
            }
        }
    }

    Ok(entry_offset)
}

/// Konwertuje plik wykonywalny `.app` (`MH_EXECUTE`) na `MH_DYLIB` pod `dlopen`
/// i zwraca offset wejścia z `LC_MAIN`.
pub fn convert_to_dylib(executable: &Path) -> Result<Option<u64>, String> {
    let mut data = fs::read(executable).map_err(|e| format!("Błąd odczytu pliku wykonywalnego: {e}"))?;
    let exe_name = executable
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("GuestApp");
    let mut entry: Option<u64> = None;
    for range in slices(&data)? {
        if let Some(found) = convert_slice_to_dylib(&mut data[range], exe_name)? {
            entry = Some(found);
        }
    }
    fs::write(executable, data).map_err(|e| format!("Błąd zapisu pliku wykonywalnego: {e}"))?;
    Ok(entry)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Nagłówek + jeden segment z sekcją zaczynającą się od `data_offset`.
    fn fake(data_offset: u32) -> Vec<u8> {
        let mut file = vec![0u8; 1024];
        put(&mut file, 0, MH_MAGIC_64);
        put(&mut file, 16, 1);
        put(&mut file, 20, 152);
        put(&mut file, 32, LC_SEGMENT_64);
        put(&mut file, 36, 152);
        put(&mut file, 32 + 64, 1);
        put(&mut file, 32 + 72 + 48, data_offset);
        file
    }

    #[test]
    fn adds_load_command_once() {
        let mut file = fake(512);
        inject(&mut file, "@executable_path/Frameworks/A.dylib").unwrap();
        let once = file.clone();
        inject(&mut file, "@executable_path/Frameworks/A.dylib").unwrap();
        assert_eq!(file, once);
        assert_eq!(file.len(), 1024);
        let list = commands(&file).unwrap();
        assert_eq!(list.len(), 2);
        let (kind, at, size) = list[1];
        assert_eq!(kind, LC_LOAD_DYLIB);
        assert_eq!(dylib_name(&file, at, size).unwrap(), "@executable_path/Frameworks/A.dylib");
    }

    #[test]
    fn refuses_when_no_room_or_not_macho() {
        assert!(inject(&mut fake(200), "@executable_path/Frameworks/A.dylib").is_err());
        assert!(inject(&mut [0u8; 64], "x").is_err());
        assert!(inject(&mut [], "x").is_err());
    }

    #[test]
    fn converts_execute_to_dylib_and_removes_lc_main() {
        let mut file = vec![0u8; 1024];
        put(&mut file, 0, MH_MAGIC_64);
        put(&mut file, 4, CPU_ARM64);
        put(&mut file, 12, MH_EXECUTE);
        put(&mut file, 16, 2);
        put(&mut file, 20, 96);
        // LC_SEGMENT_64 (__PAGEZERO)
        put(&mut file, 32, LC_SEGMENT_64);
        put(&mut file, 36, 72);
        file[40..50].copy_from_slice(b"__PAGEZERO");
        // LC_MAIN
        put(&mut file, 104, LC_MAIN);
        put(&mut file, 108, 24);
        file[112..120].copy_from_slice(&0x4000u64.to_le_bytes());

        let entry = convert_slice_to_dylib(&mut file, "Demo").unwrap();
        assert_eq!(entry, Some(0x4000));
        assert_eq!(le(&file, 12).unwrap(), MH_DYLIB);
        assert!(le(&file, 16).unwrap() >= 1);
        assert_eq!(&file[40..49], b"__ARIVAPZ");
    }

    /// Prawdziwy program i dylib z clanga: po wstrzyknięciu dylib musi się załadować.
    #[cfg(target_os = "macos")]
    #[test]
    fn injected_binary_loads_the_dylib() {
        use std::process::Command;
        let app = std::env::temp_dir().join(format!("ariva-macho-{}", std::process::id()));
        fs::create_dir_all(&app).unwrap();
        fs::write(app.join("main.c"), "int main(void){return 0;}").unwrap();
        fs::write(
            app.join("tweak.c"),
            "#include <unistd.h>\n__attribute__((constructor)) static void hi(void){write(1,\"wstrzykniety\",12);}",
        )
        .unwrap();
        let run = |program: &str, args: &[&str]| {
            let out = Command::new(program).args(args).current_dir(&app).output().unwrap();
            assert!(out.status.success(), "{program}: {}", String::from_utf8_lossy(&out.stderr));
            out.stdout
        };
        run("clang", &["-arch", "arm64", "main.c", "-o", "main", "-Wl,-headerpad,0x400"]);
        run("clang", &["-arch", "arm64", "-dynamiclib", "tweak.c", "-o", "Tweak.dylib"]);
        inject_all(&app, &app.join("main"), &[app.join("Tweak.dylib")]).unwrap();
        run("codesign", &["-f", "-s", "-", "Frameworks/Tweak.dylib"]);
        run("codesign", &["-f", "-s", "-", "main"]);
        assert_eq!(run("./main", &[]), b"wstrzykniety");
        fs::remove_dir_all(app).unwrap();
    }
}
