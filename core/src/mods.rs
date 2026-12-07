//! Zmiany w aplikacji przed podpisaniem: nazwa, bundle id, ikona i dyliby.

use std::{
    fs,
    path::{Path, PathBuf},
};

use plist::{Dictionary, Value};
use serde::Deserialize;

#[derive(Deserialize, Default)]
#[serde(default)]
pub struct Mods {
    pub name: String,
    pub bundle_id: String,
    /// Gotowe pliki PNG o nazwach z `ICON_FILES`.
    pub icon_files: Vec<PathBuf>,
    pub dylibs: Vec<PathBuf>,
    /// Usuwa rozszerzenia i aplikację Watch: każde zajmuje osobne App ID z limitu 10 na tydzień.
    pub remove_extensions: bool,
    /// Tylko przy ponownym podpisaniu samej ArivaStore: katalogi `.app` wbudowywane w `LCBaked/`.
    pub bake: Vec<PathBuf>,
    /// Nazwy katalogów `.app` usuwane z `LCBaked/`.
    pub unbake: Vec<String>,
}

/// Rozpakowuje IPA do `work`, nanosi zmiany i zwraca ścieżkę katalogu `.app`.
///
/// isideload zawsze dopisuje do bundle ID `.TEAMID`. Jeśli IPA już go ma (np. wyeksportowane
/// z urządzenia), usuwamy dopisek, żeby aplikacja nie powstała obok jako `id.TEAM.TEAM`.
pub fn prepare(ipa: &Path, work: &Path, mods: &Mods) -> Result<PathBuf, String> {
    let _ = fs::remove_dir_all(work);
    if ipa.is_dir() {
        // Zainstalowana aplikacja (np. sam ArivaStore): kopiujemy ją jak rozpakowane IPA.
        let target = work.join("Payload").join(ipa.file_name().ok_or("Błędna ścieżka aplikacji")?);
        copy_dir(ipa, &target)?;
        bake(&target, mods)?;
        apply(&target, mods)?;
        if mods.bundle_id.is_empty() {
            strip_team_suffix(&target)?;
        }
        return Ok(target);
    }
    let file = fs::File::open(ipa).map_err(|e| format!("Nie można otworzyć IPA: {e}"))?;
    zip::ZipArchive::new(file)
        .and_then(|mut archive| archive.extract(work))
        .map_err(|e| format!("Nie można rozpakować IPA: {e}"))?;

    let app = fs::read_dir(work.join("Payload"))
        .map_err(|_| "W IPA nie ma folderu Payload")?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .find(|path| path.is_dir() && path.extension().is_some_and(|e| e == "app"))
        .ok_or("W IPA nie ma aplikacji")?;
    apply(&app, mods)?;
    if mods.bundle_id.is_empty() {
        strip_team_suffix(&app)?;
    }
    Ok(app)
}

/// Wbudowuje aplikacje gości w pakiet gospodarza. Dzięki temu są podpisane razem z nim przy instalacji,
/// a iOS ładuje ich pliki wykonywalne jak zwykłe biblioteki własnej aplikacji.
fn bake(host: &Path, mods: &Mods) -> Result<(), String> {
    let baked = host.join("LCBaked");
    for name in &mods.unbake {
        if name.contains('/') || name.starts_with('.') {
            return Err(format!("Błędna nazwa aplikacji: {name}"));
        }
        let _ = fs::remove_dir_all(baked.join(name));
    }
    for source in &mods.bake {
        let name = source.file_name().ok_or("Błędna ścieżka aplikacji do wbudowania")?;
        if !source.join("Info.plist").is_file() {
            return Err(format!("{} nie jest aplikacją", source.display()));
        }
        let target = baked.join(name);
        let _ = fs::remove_dir_all(&target);
        copy_dir(source, &target)?;
    }
    if baked.is_dir() && fs::read_dir(&baked).map_err(|e| e.to_string())?.next().is_none() {
        let _ = fs::remove_dir(&baked);
    }
    Ok(())
}

fn copy_dir(from: &Path, to: &Path) -> Result<(), String> {
    fs::create_dir_all(to).map_err(|e| e.to_string())?;
    for entry in fs::read_dir(from).map_err(|e| e.to_string())?.filter_map(Result::ok) {
        let target = to.join(entry.file_name());
        let kind = entry.file_type().map_err(|e| e.to_string())?;
        if kind.is_dir() {
            copy_dir(&entry.path(), &target)?;
        } else if kind.is_symlink() {
            let link = fs::read_link(entry.path()).map_err(|e| e.to_string())?;
            std::os::unix::fs::symlink(link, &target).map_err(|e| e.to_string())?;
        } else {
            fs::copy(entry.path(), &target).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

/// Odcina z końca bundle ID sufiks wyglądający na Team ID (10 znaków A-Z/0-9 z cyfrą).
/// Dzięki temu aplikacja podpisana kiedyś innym kontem (albo wyciągnięta z iPhone'a) nie dostaje
/// drugiego sufiksu i ma to samo ID co jej poprzednia wersja, więc instalacja ją zastępuje.
pub fn without_team_suffix(id: &str) -> &str {
    let mut id = id;
    while let Some((rest, last)) = id.rsplit_once('.') {
        let team_like = last.len() == 10
            && last.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
            && last.bytes().any(|b| b.is_ascii_digit());
        if team_like && rest.contains('.') {
            id = rest;
        } else {
            break;
        }
    }
    id
}

fn strip_team_suffix(app: &Path) -> Result<(), String> {
    let info_path = app.join("Info.plist");
    let mut info = read_plist(&info_path)?;
    let Some(old) = info.get("CFBundleIdentifier").and_then(Value::as_string) else {
        return Ok(());
    };
    let new = without_team_suffix(old);
    if new == old {
        return Ok(());
    }
    let (old, new) = (old.to_string(), new.to_string());
    rename_extensions(app, &old, &new)?;
    info.insert("CFBundleIdentifier".into(), new.into());
    write_plist(&info_path, info)
}

fn read_plist(path: &Path) -> Result<Dictionary, String> {
    Value::from_file(path)
        .ok()
        .and_then(Value::into_dictionary)
        .ok_or_else(|| format!("Nie można odczytać {}", path.display()))
}

fn write_plist(path: &Path, dict: Dictionary) -> Result<(), String> {
    Value::Dictionary(dict)
        .to_file_binary(path)
        .map_err(|e| e.to_string())
}

fn apply(app: &Path, mods: &Mods) -> Result<(), String> {
    let info_path = app.join("Info.plist");
    let mut info = read_plist(&info_path)?;

    if mods.remove_extensions {
        for folder in ["PlugIns", "Extensions", "Watch", "WatchKit", "_WatchKitStub"] {
            let _ = fs::remove_dir_all(app.join(folder));
        }
    }

    if !mods.name.is_empty() {
        // Tylko nazwa wyświetlana: CFBundleName trafia do nazwy App ID u Apple.
        info.insert("CFBundleDisplayName".into(), mods.name.clone().into());
        remove_localized_names(app)?;
    }

    if !mods.bundle_id.is_empty() {
        let new = mods.bundle_id.as_str();
        let valid = new.contains('.')
            && new
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-');
        if !valid {
            return Err("Bundle ID może mieć tylko litery a-z, cyfry, kropki i myślniki, np. com.ja.gra".into());
        }
        let old = info
            .get("CFBundleIdentifier")
            .and_then(Value::as_string)
            .ok_or("Aplikacja nie ma bundle ID")?
            .to_string();
        rename_extensions(app, &old, new)?;
        info.insert("CFBundleIdentifier".into(), new.into());
    }

    if !mods.icon_files.is_empty() {
        set_icon(app, &mut info, &mods.icon_files)?;
    }

    if !mods.dylibs.is_empty() {
        let executable = info
            .get("CFBundleExecutable")
            .and_then(Value::as_string)
            .ok_or("Aplikacja nie ma pliku wykonywalnego")?;
        crate::macho::inject_all(app, &app.join(executable), &mods.dylibs)?;
    }

    write_plist(&info_path, info)
}

/// Rozszerzenia muszą mieć bundle ID zaczynające się od ID aplikacji.
fn rename_extensions(app: &Path, old: &str, new: &str) -> Result<(), String> {
    for folder in ["PlugIns", "Extensions"] {
        let Ok(entries) = fs::read_dir(app.join(folder)) else {
            continue;
        };
        for entry in entries.filter_map(Result::ok) {
            let path = entry.path().join("Info.plist");
            if !path.is_file() {
                continue;
            }
            let mut info = read_plist(&path)?;
            let renamed = info
                .get("CFBundleIdentifier")
                .and_then(Value::as_string)
                .and_then(|id| id.strip_prefix(old))
                .filter(|rest| rest.starts_with('.'))
                .map(|rest| format!("{new}{rest}"));
            if let Some(id) = renamed {
                info.insert("CFBundleIdentifier".into(), id.into());
                write_plist(&path, info)?;
            }
        }
    }
    Ok(())
}

/// Tłumaczenia w InfoPlist.strings mają pierwszeństwo przed Info.plist.
fn remove_localized_names(app: &Path) -> Result<(), String> {
    for entry in fs::read_dir(app).map_err(|e| e.to_string())?.filter_map(Result::ok) {
        let strings = entry.path().join("InfoPlist.strings");
        if entry.path().extension().is_none_or(|e| e != "lproj") || !strings.is_file() {
            continue;
        }
        // Pliki w formacie, którego nie umiemy odczytać, zostają bez zmian.
        if let Ok(mut dict) = read_plist(&strings)
            && dict.remove("CFBundleDisplayName").is_some()
        {
            write_plist(&strings, dict)?;
        }
    }
    Ok(())
}

fn set_icon(app: &Path, info: &mut Dictionary, files: &[PathBuf]) -> Result<(), String> {
    for file in files {
        let name = file.file_name().ok_or("Błędna nazwa ikony")?;
        fs::copy(file, app.join(name)).map_err(|e| format!("Ikona: {e}"))?;
    }
    for (key, names) in [
        ("CFBundleIcons", &["ArivaIcon60x60"][..]),
        ("CFBundleIcons~ipad", &["ArivaIcon60x60", "ArivaIcon76x76", "ArivaIcon83.5x83.5"][..]),
    ] {
        // Bez CFBundleIconName iOS nie bierze ikony z Assets.car.
        let mut primary = Dictionary::new();
        primary.insert(
            "CFBundleIconFiles".into(),
            Value::Array(names.iter().map(|&n| n.into()).collect()),
        );
        let mut icons = Dictionary::new();
        icons.insert("CFBundlePrimaryIcon".into(), Value::Dictionary(primary));
        info.insert(key.into(), Value::Dictionary(icons));
    }
    info.remove("CFBundleIconName");
    info.remove("CFBundleIconFiles");
    info.remove("CFBundleIconFile");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plist_with(id: &str) -> Dictionary {
        let mut dict = Dictionary::new();
        dict.insert("CFBundleIdentifier".into(), id.into());
        dict.insert("CFBundleName".into(), "Stara".into());
        dict.insert("CFBundleIconName".into(), "AppIcon".into());
        dict
    }

    #[test]
    fn renames_app_extensions_and_replaces_icon() {
        let root = std::env::temp_dir().join(format!("ariva-mods-{}", std::process::id()));
        let app = root.join("A.app");
        let ext = app.join("PlugIns/W.appex");
        fs::create_dir_all(&ext).unwrap();
        write_plist(&app.join("Info.plist"), plist_with("com.old.app")).unwrap();
        write_plist(&ext.join("Info.plist"), plist_with("com.old.app.widget")).unwrap();
        let icon = root.join("ArivaIcon60x60@2x.png");
        fs::write(&icon, b"png").unwrap();

        let mods = Mods {
            name: "Nowa ą".into(),
            bundle_id: "com.new.app".into(),
            icon_files: vec![icon],
            dylibs: vec![],
            remove_extensions: false,
            bake: vec![],
            unbake: vec![],
        };
        apply(&app, &mods).unwrap();

        let info = read_plist(&app.join("Info.plist")).unwrap();
        let text = |d: &Dictionary, k: &str| d.get(k).and_then(Value::as_string).map(str::to_string);
        assert_eq!(text(&info, "CFBundleIdentifier").unwrap(), "com.new.app");
        assert_eq!(text(&info, "CFBundleDisplayName").unwrap(), "Nowa ą");
        assert_eq!(text(&info, "CFBundleName").unwrap(), "Stara");
        assert!(!info.contains_key("CFBundleIconName"));
        assert!(app.join("ArivaIcon60x60@2x.png").is_file());
        let widget = read_plist(&ext.join("Info.plist")).unwrap();
        assert_eq!(text(&widget, "CFBundleIdentifier").unwrap(), "com.new.app.widget");

        let bad = Mods { bundle_id: "zły id".into(), ..Mods::default() };
        assert!(apply(&app, &bad).is_err());

        let strip = Mods { remove_extensions: true, ..Mods::default() };
        apply(&app, &strip).unwrap();
        assert!(!app.join("PlugIns").exists());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn apps_are_baked_and_unbaked() {
        let root = std::env::temp_dir().join("ariva-bake-test");
        let _ = fs::remove_dir_all(&root);
        let host = root.join("Host.app");
        let guest = root.join("Guest.app");
        fs::create_dir_all(&host).unwrap();
        fs::create_dir_all(&guest).unwrap();
        fs::write(guest.join("Info.plist"), b"x").unwrap();
        fs::write(guest.join("Guest"), b"bin").unwrap();
        let add = Mods { bake: vec![guest.clone()], ..Mods::default() };
        bake(&host, &add).unwrap();
        assert!(host.join("LCBaked/Guest.app/Guest").is_file());
        let del = Mods { unbake: vec!["Guest.app".into()], ..Mods::default() };
        bake(&host, &del).unwrap();
        assert!(!host.join("LCBaked").exists());
        let bad = Mods { unbake: vec!["../x".into()], ..Mods::default() };
        assert!(bake(&host, &bad).is_err());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn team_suffix_is_removed_once() {
        let dir = std::env::temp_dir().join("ariva-suffix-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("PlugIns/W.appex")).unwrap();
        write_plist(&dir.join("Info.plist"), plist_with("com.x.game.ABCDE12345")).unwrap();
        write_plist(
            &dir.join("PlugIns/W.appex/Info.plist"),
            plist_with("com.x.game.ABCDE12345.widget"),
        )
        .unwrap();
        strip_team_suffix(&dir).unwrap();
        let id = |p: &str| {
            read_plist(&dir.join(p)).unwrap()["CFBundleIdentifier"]
                .as_string()
                .unwrap()
                .to_string()
        };
        assert_eq!(id("Info.plist"), "com.x.game");
        assert_eq!(id("PlugIns/W.appex/Info.plist"), "com.x.game.widget");
        strip_team_suffix(&dir).unwrap();
        assert_eq!(id("Info.plist"), "com.x.game");
        assert_eq!(without_team_suffix("com.x.game.ABCDE12345.GTP6P7359F"), "com.x.game");
        assert_eq!(without_team_suffix("com.x.PLAYGROUND"), "com.x.PLAYGROUND");
        let _ = fs::remove_dir_all(&dir);
    }
}
