# [ RIGLAB ● ] Sync

Menüleisten-App für macOS: spiegelt die Ableton-Session von Rechner **A (Main)** per Klick auf Rechner **B (Backup)**, direkt über das lokale Netzwerk. Es ist keine Dateifreigabe nötig.

## So funktioniert's

- Auf **beiden** Rechnern läuft dieselbe App. Im Menü wählst du `A · MAIN` oder `B · BACKUP`.
- **B** wählt seinen Zielordner und ist dann empfangsbereit. Er wird per Bonjour im Netzwerk angekündigt.
- **A** wählt den Quellordner, findet B automatisch und überträgt mit **JETZT SYNCEN** (oder ⏎ im geöffneten Menü) nur geänderte Dateien (Größe und Änderungsdatum).
- Auf B werden Dateien erst in eine temporäre Datei geschrieben und dann ersetzt. Ein abgebrochener Sync hinterlässt so keine halben Dateien.
- Auf A gelöschte Dateien bleiben auf B erhalten.
- Das Menüleisten-Symbol `[ ● ]` zeigt den Zustand: gefüllt = verbunden/bereit, Ring = kein Partner, blinkt = Sync läuft.
- **Ableton neu laden (B):** Nach einem Sync mit Änderungen beendet RigLab Sync auf B Ableton Live und öffnet das zuletzt gespeicherte Set (`.als`) aus dem Zielordner neu. Das passiert nur, wenn Live auf B lief. Abschaltbar im Popover unter „Ableton nach Sync neu laden“. Nicht während einer laufenden Show syncen!
- **Updates:** RigLab Sync prüft beim Start und alle 6 Stunden auf ein neues Release. Mit „Installieren“ lädt die App das Update, ersetzt sich selbst und startet neu. Manuell über „Nach Updates suchen“.

## Installation

1. Die neueste `RigLab-Sync-x.y.z.zip` unter **Releases** oder **Actions** herunterladen und entpacken.
2. `RigLab Sync.app` in den Ordner **Programme** ziehen.
3. Die App ist nicht notarisiert. Beim ersten Start deshalb **Systemeinstellungen → Datenschutz & Sicherheit → „Trotzdem öffnen“** wählen oder im Terminal einmal ausführen:
   `xattr -dr com.apple.quarantine "/Applications/RigLab Sync.app"`
4. Die Frage nach dem **lokalen Netzwerk** mit „Erlauben“ beantworten. Das ist auf beiden Rechnern nötig.
5. Optional „Beim Anmelden starten“ aktivieren.

Voraussetzung: macOS 13 Ventura oder neuer, beide Rechner im selben Netzwerk.

## Selbst bauen

```bash
bash scripts/build.sh   # benötigt Xcode Command Line Tools
```

RigLab · Custom Playback & Stage Systems · by Event2Me
