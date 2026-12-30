//! Zmiany w aplikacji przed podpisaniem: nazwa, bundle id, ikona i dyliby.

use std::io::Read as _;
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
}

/// Zapisuje do `out` największą ikonę aplikacji z pliku IPA (bez rozpakowywania reszty).
pub fn extract_icon(ipa: &Path, out: &Path) -> Result<(), String> {
    let file = fs::File::open(ipa).map_err(|e| e.to_string())?;
    let mut zip = zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
    let names: Vec<String> = zip.file_names().filter_map(Result::ok).map(|n| n.into_owned()).collect();
    // Tylko pliki leżące bezpośrednio w Payload/Nazwa.app/.
    let top = |name: &str| -> Option<(String, String)> {
        let mut parts = name.split('/');
        match (parts.next(), parts.next(), parts.next(), parts.next()) {
            (Some("Payload"), Some(app), Some(file), None) if app.ends_with(".app") => {
                Some((app.to_string(), file.to_string()))
            }
            _ => None,
        }
    };
    let app = names
        .iter()
        .find_map(|n| top(n).filter(|(_, f)| f == "Info.plist"))
        .ok_or("No Info.plist")?
        .0;
    let mut data = Vec::new();
    zip.by_name(&format!("Payload/{app}/Info.plist"))
        .map_err(|e| e.to_string())?
        .read_to_end(&mut data)
        .map_err(|e| e.to_string())?;
    let info = Value::from_reader(std::io::Cursor::new(data)).map_err(|e| e.to_string())?;
    let mut declared = Vec::new();
    for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
        let files = info
            .as_dictionary()
            .and_then(|d| d.get(key))
            .and_then(Value::as_dictionary)
            .and_then(|d| d.get("CFBundlePrimaryIcon"))
            .and_then(Value::as_dictionary)
            .and_then(|d| d.get("CFBundleIconFiles"))
            .and_then(Value::as_array);
        declared.extend(files.into_iter().flatten().filter_map(Value::as_string).map(str::to_string));
    }
    let pngs: Vec<(String, String)> = names
        .iter()
        .filter_map(|n| {
            let (dir, file) = top(n)?;
            (dir == app && file.ends_with(".png")).then(|| (n.clone(), file))
        })
        .collect();
    let matching = |test: &dyn Fn(&str) -> bool| -> Vec<&String> {
        pngs.iter().filter(|(_, f)| test(f)).map(|(n, _)| n).collect()
    };
    let mut found = matching(&|f| declared.iter().any(|d| f.starts_with(d.trim_end_matches(".png"))));
    if found.is_empty() {
        found = matching(&|f| f.starts_with("AppIcon") || f.starts_with("Icon"));
    }
    let mut best: Option<(u64, &String)> = None;
    for name in found {
        let size = zip.by_name(name).map_err(|e| e.to_string())?.size();
        if best.is_none_or(|(s, _)| size > s) {
            best = Some((size, name));
        }
    }
    let (_, name) = best.ok_or("No icon")?;
    let mut icon = Vec::new();
    zip.by_name(name)
        .map_err(|e| e.to_string())?
        .read_to_end(&mut icon)
        .map_err(|e| e.to_string())?;
    fs::write(out, icon).map_err(|e| e.to_string())
}

/// Rozpakowuje IPA do `work`, nanosi zmiany i zwraca ścieżkę katalogu `.app`.
///
/// isideload zawsze dopisuje do bundle ID `.TEAMID`. Jeśli IPA już go ma (np. wyeksportowane
/// z urządzenia), usuwamy dopisek, żeby aplikacja nie powstała obok jako `id.TEAM.TEAM`.
pub fn prepare(ipa: &Path, work: &Path, mods: &Mods) -> Result<PathBuf, String> {
    let _ = fs::remove_dir_all(work);
    if ipa.is_dir() {
        // Zainstalowana aplikacja (np. sam ArivaStore): kopiujemy ją jak rozpakowane IPA.
        let target = work.join("Payload").join(ipa.file_name().ok_or("Invalid app path")?);
        copy_dir(ipa, &target)?;
        apply(&target, mods)?;
        if mods.bundle_id.is_empty() {
            strip_team_suffix(&target)?;
        }
        return Ok(target);
    }
    let file = fs::File::open(ipa).map_err(|e| format!("Cannot open IPA: {e}"))?;
    zip::ZipArchive::new(file)
        .and_then(|mut archive| archive.extract(work))
        .map_err(|e| format!("Cannot extract IPA: {e}"))?;

    let app = fs::read_dir(work.join("Payload"))
        .map_err(|_| "IPA is missing the Payload folder")?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .find(|path| path.is_dir() && path.extension().is_some_and(|e| e == "app"))
        .ok_or("No app bundle found in IPA")?;
    apply(&app, mods)?;
    if mods.bundle_id.is_empty() {
        strip_team_suffix(&app)?;
    }
    Ok(app)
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
        .ok_or_else(|| format!("Cannot read {}", path.display()))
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
            return Err("Bundle ID can only contain letters a-z, digits, dots, and hyphens, e.g. com.example.app".into());
        }
        let old = info
            .get("CFBundleIdentifier")
            .and_then(Value::as_string)
            .ok_or("App is missing a bundle ID")?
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
            .ok_or("App is missing an executable")?;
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
        let name = file.file_name().ok_or("Invalid icon filename")?;
        fs::copy(file, app.join(name)).map_err(|e| format!("Icon: {e}"))?;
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

    #[test]
    fn extracts_largest_icon_from_ipa() {
        use std::io::Write as _;
        let root = std::env::temp_dir().join(format!("ariva-icon-{}", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let ipa = root.join("a.ipa");
        let mut zip = zip::ZipWriter::new(fs::File::create(&ipa).unwrap());
        for (name, data) in [
            ("Payload/A.app/Info.plist", &b"<?xml version=\"1.0\"?><plist><dict/></plist>"[..]),
            ("Payload/A.app/AppIcon60x60@2x.png", b"small"),
            ("Payload/A.app/AppIcon76x76@2x.png", b"the-largest"),
            ("Payload/A.app/PlugIns/B.appex/AppIconHuge.png", b"ignored-because-nested"),
        ] {
            zip.start_file(name, zip::write::SimpleFileOptions::default()).unwrap();
            zip.write_all(data).unwrap();
        }
        zip.finish().unwrap();
        extract_icon(&ipa, &root.join("out.png")).unwrap();
        assert_eq!(fs::read(root.join("out.png")).unwrap(), b"the-largest");
        fs::remove_dir_all(root).unwrap();
    }
}
