# Notencloud 🎵

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)](https://flutter.dev)
[![License: CC BY-NC-SA 4.0](https://img.shields.io/badge/License-CC%20BY--NC--SA%204.0-lightgrey.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20iPadOS%20%7C%20Web-brightgreen)]()
[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.25490225.svg)](https://doi.org/10.5281/zenodo.25490225)

**Notencloud** ist eine moderne, native Open-Source Noten-App für Blasorchester, Chöre und Ensembles. Sie verbindet nahtlose **Nextcloud-Synchronisation (WebDAV)** mit **intelligentem Stimmen-Matching**, **Apple Pencil & Stylus-Stiftunterstützung** sowie **benutzerspezifischer Cloud-Sicherung von Notizen**.

---

## ✨ Features im Überblick

### ☁️ 1. Nahtlose Nextcloud-Integration (WebDAV)
- **1-Klick Browser Login (Login Flow v2):** Anmeldung direkt im Web-Browser ohne manuelle Token-Generierung. Alternativ steht der klassische Login (Passwort/App-Passwort) zur Verfügung.
- **1-Klick Setup-Link:** Bandmitglieder können per Einladungslink (`notencloud://setup?server=...&folder=...`) über das native Teilen-Menü (WhatsApp, E-Mail, AirDrop etc.) in Sekunden eingerichtet werden.
- **100 % Offline-First:** Alle Noten, Setlisten und Anmerkungen werden lokal gecacht. Auf der Bühne und in der Probe ist kein Internetzugang erforderlich.
- **Hintergrund-Delta-Sync:** Prüft beim Start leise im Hintergrund auf Änderungen und lädt neue Stücke automatisch vor.

### 🎷 2. Smart Voice Matching & Orchesterfilter
- **Automatisches Stimmen-Matching:** Einmaliges Profil einstellen (z. B. *1. Trompete in B♭* oder *2. Altsaxophon in Es*). Beim Öffnen eines Stücks wählt die App automatisch das passende Notenblatt.
- **Transparente Ausweichstimmen:** Fehlt eine Einzelstimme, greift die App automatisch auf Kombistimmen (z. B. `Trompete 1-2.pdf`) oder Nachbarstimmen zurück und kennzeichnet dies mit einem bernsteinfarbenen Badge (`Keine 2. St. • Ersatz: Trompete 1.pdf`).
- **Strenge Orchester-Filterung:** Der dynamische Register-Filter zeigt nur echte Orchester-Instrumente an und filtert Ordner- oder Stücknamen zuverlässig heraus.
- **Live-Zwei-Wege-Sync:** Änderungen in den Einstellungen aktualisieren sofort den Filter und die Notenliste in Echtzeit.

### 🥁 3. Percussion-Spezialisierung & 1-Tap Schnellauswahl
- **Einheitliche Percussion-Gruppe:** Sämtliche Schlagwerk-Stimmen (Schlagzeug, Drums, Snare, Pauken, Timpani, Mallets, Glockenspiel, Xylophon, Marimba, Vibraphon, Becken etc.) werden im Register einheitlich als **Percussion** zusammengefasst.
- **1-Tap Schnellauswahl:** Schlagzeuger können direkt in der Notenübersicht mit einem Klick zwischen ihren Rollen umschalten:
  - `[ Alle ]` – Alle Stimmen des Schlagwerks anzeigen
  - `[ Schlagzeug ]` – Schlagzeug, Drumset, Snare, Becken & Percussion
  - `[ Pauken ]` – Pauken / Timpani
  - `[ Mallets ]` – Glockenspiel, Xylophon, Marimba, Vibraphon, Mellods
- Beim Umschalten auf z. B. *Pauken* matchen sofort alle Stücke mit Pauken-Part als Hauptstimme.

### ✍️ 4. Digitale Notizen & Stylus-Unterstützung (Apple Pencil / S-Pen)
- **Flüssiges Zeichnen:** Unterstützt Apple Pencil (iPad) und Samsung S-Pen (Android) mit Handballenerkennung (Palm Rejection).
- **Werkzeuge:** Notizstift (verschiedene Farben), halbtransparenter Textmarker, Radierer, Text-Notizen (z. B. Dirigenten-Rot) sowie Undo/Redo.
- **Nicht-destruktiv:** Die Original-PDFs auf Nextcloud bleiben unangetastet. Notizen werden als Vektordaten gespeichert.
- **Private Nextcloud-Synchronisation:** Notizen werden benutzerspezifisch unter `_Notizen/<Benutzer>/...` gesichert. Jeder Musiker behält seine eigenen Notizen und hat sie auf Tablet und Smartphone stets synchron.

### 📋 5. Setlisten- & Auftritts-Manager
- Erstellung und Verwaltung von Konzert- und Probenprogrammen.
- Drag & Drop zum Umsortieren von Stücken und Einfügen von Pausen-Markern.
- Notizen pro Stück (z. B. *„Ohne Wiederholung“*, *„Attacca“*).
- **Cloud-Synchronisation:** Setlisten werden in `_Setlisten/` synchronisiert und stehen dem gesamten Orchester zur Verfügung, sobald dieser Ordner in der Nextcloud für alle freigegeben ist.

### 🔍 6. Vollbild & Zoom
- **Doppeltippen-Vollbild:** Ein Doppeltippen auf das Notenblatt schaltet die Leisten aus und maximiert die Noten.
- **Floating Zoom-Kapsel:** Feine Zoomstufen (`[-]`, `[Fit]`, `[+]`) und flüssiges Pinch-to-Zoom mit zwei Fingern.

---

## 🏛️ Für den eigenen Verein einrichten

Notencloud braucht keinen eigenen Server. Es genügen eine **Nextcloud** (z. B. Hetzner
Storage Share) für die Noten und ein **einfaches Webhosting mit PHP** für die Web-App:

1. In der Nextcloud die Ordner `Noten` und `_Setlisten` anlegen und für die Mitglieder freigeben.
2. [`install.php`](https://github.com/Mindstorms123/notencloud/releases/latest/download/install.php)
   in einen **eigenen, leeren Ordner** (eigene Subdomain) auf dem Webhosting laden und im Browser öffnen –
   nicht in den Ordner der Vereins-Webseite.
3. Vereinsname und Nextcloud-Adresse eintragen – das Skript lädt die App und richtet sie ein.

Updates laufen später über dieselbe Seite. Die ganze Anleitung mit Freigaben, Sicherheit
und Fehlersuche: **[docs/webhosting.md](docs/webhosting.md)**

Noten einscannen und einsortieren lassen – Prompts für Claude und ein Skript, das
Stapel-Scans in Einzelstimmen teilt: **[docs/digitalisieren-mit-claude.md](docs/digitalisieren-mit-claude.md)**

---

## 📲 Installation & Updates

### Web-App (iPad, iPhone, PC)
Die Adresse eures Vereins im Browser öffnen. Auf iPad und iPhone in Safari: *Teilen › Zum Home-Bildschirm* –
danach startet Notencloud wie eine App und funktioniert auch ohne Internet.

### Direkt-Update in der App (In-App APK Updater)
1. Öffne in der App den Tab **Einstellungen**.
2. Tippe unter **App-Updates & APK** auf **„Prüfen“**.
3. Bei Verfügbarkeit einer neueren Version kann die APK mit einem Fingertipp direkt heruntergeladen und installiert werden.

### Pixel Schnell-Installation per ADB
Entwickler und Nutzer mit aktiviertem USB-/WLAN-Debugging können die App mit einem einzigen Befehl bauen, übertragen und auf dem Pixel starten:
```bash
./install_pixel.sh          # Baut Release-APK, installiert & startet auf Pixel
./install_pixel.sh --debug  # Schneller Debug-Build für schnelle Tests
```

### Manuelle APK-Installation
1. Lade die neueste `app-release.apk` aus den [GitHub Releases](https://github.com/Mindstorms123/notencloud/releases) herunter.
2. Öffne die APK auf deinem Android-Gerät (Installation aus unbekannten Quellen erlauben).
3. Öffne die App und melde dich über den Web-Browser bei deiner Nextcloud an.

---

## 🛠️ Bauanleitung (Build Instructions)

### Voraussetzungen
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Version 3.24+ empfohlen)
- Android SDK (für Android-Builds)
- Xcode (auf macOS, für iOS / iPadOS-Builds)

```bash
# Repository klonen
git clone https://github.com/Mindstorms123/notencloud.git
cd notencloud

# Abhängigkeiten installieren
flutter pub get

# Tests ausführen
flutter test
test/hosting/run.sh        # Einrichtung und Proxy fürs Webhosting
```

### 🌐 Web-Paket bauen

```bash
scripts/build_web.sh       # → build/notencloud-web.zip, build/install.php
```

Das Paket ist für jeden Verein dasselbe; die Vereinsdaten schreibt `install.php` auf dem
Webhosting in `config.json`. Bei jedem veröffentlichten Release hängt GitHub Actions das
Paket automatisch an.

---

### 🤖 Android bauen

```bash
# Debug APK bauen:
flutter build apk --debug
# Ausgabepfad: build/app/outputs/flutter-apk/app-debug.apk

# Release APK bauen:
flutter build apk --release
# Ausgabepfad: build/app/outputs/flutter-apk/app-release.apk

# Android App Bundle für Google Play Store:
flutter build appbundle --release
# Ausgabepfad: build/app/outputs/bundle/release/app-release.aab
```

---

### 🍏 iOS / iPadOS bauen & installieren

Für Apple-Geräte (iPhone & iPad) kann Notencloud auf einem Mac gebaut und kostenfrei installiert werden:

#### Methode 1: Direkt über Xcode mit kostenloser Apple ID (Personal Team)
1. Öffne das iOS-Projekt in Xcode:
   ```bash
   open ios/Runner.xcworkspace
   ```
2. Schließe dein iPad oder iPhone per USB-Kabel an den Mac an.
3. Wähle in Xcode das Target **Runner** -> Reiter **Signing & Capabilities**.
4. Setze ein Häkchen bei **Automatically manage signing**.
5. Wähle unter **Team** deine persönliche Apple ID aus (hierfür ist **kein** kostenpflichtiges Apple Developer Program erforderlich).
6. Passe gegebenenfalls die Bundle Identifier an (z. B. `de.deinname.notencloud`).
7. Wähle oben als Zielgerät dein iPad/iPhone aus und klicke auf **Run (▶)**.
8. Auf dem iPad: Unter *Einstellungen -> Allgemein -> VPN und Geräteverwaltung* deiner Apple ID vertrauen.

#### Methode 2: IPA erstellen & Sideloading (AltStore / Sideloadly)
1. Erstelle das Release-Paket auf dem Mac:
   ```bash
   flutter build ios --release --no-codesign
   ```
2. Verpacke die erstellte App in eine `.ipa`-Datei:
   ```bash
   mkdir -p Payload
   cp -r build/ios/iphoneos/Runner.app Payload/
   zip -r notencloud.ipa Payload
   rm -rf Payload
   ```
3. Installiere die `notencloud.ipa` über Tools wie **AltStore**, **Sideloadly** oder **LiveContainer** direkt auf deinem iPad.

---

## 📁 Empfohlene Ordnerstruktur auf Nextcloud

Zwei Ordner auf oberster Ebene, beide für die Gruppe der Mitglieder freigegeben
(Einzelheiten und Rechte: [docs/webhosting.md](docs/webhosting.md#schritt-1--nextcloud-vorbereiten)):

```text
Nextcloud/
├── _Setlisten/                               <-- Setlisten und Vereinsdatei (für alle, mit Schreibrecht)
│   ├── 2026-12-15_Weihnachtskonzert.json
│   └── club_config.json
│
└── Noten/                                    <-- Notenordner in den App-Einstellungen
    │
    ├── _Notizen/                             <-- Eintragungen je Mitglied (legt die App an)
    │   ├── musiker_anna/
    │   └── musiker_ben/
    │
    ├── 01_Aktuelle Noten/                    <-- Kategorie
    │   ├── Alte Kameraden/                   <-- ein Ordner je Stück
    │   │   ├── Partitur.pdf
    │   │   ├── Flöte 1.pdf                   <-- eine PDF je Stimme
    │   │   ├── Klarinette 1 in B.pdf
    │   │   ├── Altsaxophon 1 in Es.pdf
    │   │   ├── Trompete 1 in B.pdf
    │   │   ├── Posaune 1 in C.pdf
    │   │   ├── Schlagzeug.pdf
    │   │   └── Pauken.pdf
    │   │
    │   └── Bohemian Rhapsody/
    │       ├── Partitur.pdf
    │       ├── Trompete 1.pdf
    │       └── Mallets.pdf
    │
    └── 02_Archiv/
        └── ...
```

---

## 📄 Lizenz

Dieses Projekt steht unter der **Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International License (CC BY-NC-SA 4.0)**.

- **Erlaubt:** Teilen, Kopieren, Weiterverbreiten und Anpassen für private und nicht-kommerzielle Zwecke.
- **Bedingungen:** Namensnennung (*Leon Wüste / Mindstorms123*), keine kommerzielle Nutzung, Weitergabe unter gleichen Bedingungen.

Details findest du in der [LICENSE](LICENSE)-Datei.

---

**Autor:** Leon Wüste ([@Mindstorms123](https://github.com/Mindstorms123))
