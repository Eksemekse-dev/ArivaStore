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
}

impl Mods {
    pub fn is_empty(&self) -> bool {
        self.name.is_empty()
            && self.bundle_id.is_empty()
            && self.icon_files.is_empty()
            && self.dylibs.is_empty()
    }
}

/// Rozpakowuje IPA do `work`, nanosi zmiany i zwraca ścieżkę katalogu `.app`.
pub fn prepare(ipa: &Path, work: &Path, mods: &Mods) -> Result<PathBuf, String> {
    let _ = fs::remove_dir_all(work);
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
    Ok(app)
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
        fs::remove_dir_all(root).unwrap();
    }
}
