# CrateRoost

CrateRoost verwaltet zusammengehörige Ordner als Pakete auf macOS. Dazu gehören Programme, SDKs, virtuelle Datenträger, Modelle, Laufzeitumgebungen und eigene Datenbestände. Jedes Rezept legt Archivziele und zulässige Installationspfade fest.

## Bibliothek und Größen

Über der Paketliste wählt **Sortieren** die Reihenfolge. **Alphabetisch** berücksichtigt Zahlen in Paketnamen. **Zuletzt genutzt** zeigt die neueste von Spotlight gemeldete Nutzung einer Paketkomponente. **Größe** verwendet die gemessene Paketgröße beziehungsweise die Archivgröße bei ausgelagerten Paketen. Datum und Größe stehen beim jeweiligen Sortiermodus unter dem Paketnamen. Der Pfeil kehrt die Reihenfolge um. Fehlende Werte stehen in beiden Richtungen am Ende. CrateRoost merkt sich die Sortierung beim Beenden.

Beim Auslagern speichert CrateRoost ein verfügbares Nutzungsdatum im lokalen Paketbeleg. Bei älteren Archiven und bei Datenpaketen ohne Spotlight-Eintrag kann das Datum fehlen.

Die Seitenleiste zeigt die Gesamtgröße der vollständig gemessenen internen Pakete und den Anteil, der die Strukturprüfung bestanden hat. Die Prüfung läuft im Hintergrund und lässt sich mit dem Pfeil neben der Summe wiederholen. Die Detailansicht zeigt die Paketgröße und bei mehreren Komponenten den jeweiligen Anteil. Hardlinks auf dieselbe Datei zählen in der Summe einmal, auch über Paketgrenzen hinweg. Sparse-Dateien gehen mit belegten Blöcken ein. APFS-Klone und Snapshots können sich Blöcke teilen, daher kann der nach einem Transfer tatsächlich frei werdende Platz abweichen.

Pakete mit unlesbaren Verzeichnissen, fremden Eigentümern oder Spezialdateien erhalten einen Hinweis. Vollständig messbare, gesperrte Pakete zählen ausschließlich zur Gesamtgröße. Ob ein Programm oder eine Datei gerade geöffnet ist, prüft CrateRoost beim Verschieben. Externe Installationen, Archive, bloße Verweise und optionale Funde zählen nicht zur internen Summe.

## Erkennung

- **Anwendungen.** Bei bekannten Programmen prüft CrateRoost Installationspfad, Bundle-ID und ausführbare Datei. Dazu gehören Android Studio, DAZ Studio, GIMP, OBS Studio und VLC. Die vollständige Liste steht im [App-Katalog](Sources/RoostCore/AppCatalog.swift).
- **Eigenständige Datenpakete.** Die Erkennung verwendet bekannte Speicherorte und Merkmale auf der Platte, etwa die Konfiguration und Registry einer CrossOver-Bottle, das Manifest einer Rust-Toolchain oder die Installationsbelege von Homebrew. Gemeinsame Laufzeiten können unabhängig von ihren Nutzern erfasst werden. Die [Erkennungsregeln](Sources/RoostCore/DataCatalog.swift) beschreiben die unterstützten Formate.
- **Optionale Zusatzdaten.** Unter **Zugehörige Daten** erscheinen Größe, Pfad und Zuordnungsgrund. OBS-Profile und Szenensammlungen werden anhand ihres spezifischen Ordners erkannt. Allgemeine Vorschläge in Application Support beruhen auf Bundle-ID oder Programmnamen. Die Auswahl erfolgt einzeln und wird vor dem Verschieben erneut geprüft. Bei weiteren bekannten Kopien der App, überlappenden Paketen oder erkannten Cache-Verzeichnissen wird der Ordner nicht angeboten. Mit aktivierten Zusatzdaten erfolgt die Wiederherstellung am Originalpfad.
- **Gemeinsame und externe Daten.** Das Android-SDK am Standardpfad und in DAZ Studio konfigurierte Inhaltsbibliotheken erscheinen mit Datenträger als Verweise. **Größe messen** ermittelt ihren Umfang nach Ordnerauswahl. Der letzte Messwert bleibt mit Zeitstempel sichtbar. **Mit verknüpften Beständen** zeigt den Umfang des einzelnen Pakets einschließlich seiner gemessenen Verweise über Laufwerke hinweg. Interne SDKs können ein eigenes Paket bilden. Globale Cache-Verzeichnisse werden nicht als Pakete gesammelt.

## NAS-Archivordner

Unter **CrateRoost → Einstellungen …** (⌘,) lässt sich ein Ordner auf einer eingebundenen, beschreibbaren Netzwerkfreigabe festlegen. CrateRoost wählt dann bei geeigneten Paketen **NAS** vor und zeigt den Zielpfad vor dem Verschieben. Schränkt das Rezept die zulässigen Ordner ein, gilt seine Auswahlliste. Bestehende Archive behalten ihren Speicherort. **Auswahl aufheben** aktiviert wieder die Ordnerauswahl bei jedem NAS-Transfer.

## Unity auslagern

1. Unity Editor und Unity Hub beenden.
2. In CrateRoost die installierte Editorversion auswählen. Der Versionsordner umfasst Editor, Hub-Metadaten und die installierten Build-Module einschließlich eingebetteter SDKs. Die aufklappbare Modulliste stammt aus der Auswahl in `modules.json`.
3. **NAS** auswählen und das Archivziel bestätigen. Nach Übertragung und Prüfung gibt CrateRoost den lokalen Versionsordner frei.
4. Zum Weiterarbeiten das Archivvolume verbinden und **Paket wiederherstellen** wählen. Unity erhält seinen ursprünglichen Hub-Pfad. Projekte, gemeinsam genutzte Programme, Hub und Lizenzen liegen außerhalb dieses Rezepts.

## Datenübertragung und Platzbedarf

Während des Transfers zeigt CrateRoost den Fortschritt, die Datenrate der laufenden Phase in MB/s und die geschätzte Restzeit für die verbleibenden Datenphasen. Beim Archivieren umfasst die Schätzung auch das anschließende Lesen zur Prüfsummenkontrolle. Die Größe des TAR-Stroms wird beim Prüfen des Quellbestands geschätzt. Sobald das Archiv vorliegt, gelten die tatsächlichen Teilgrößen. Für die abschließende Prüfung und Freigabe der Quellpfade zeigt die App den Arbeitsschritt an.

Der macOS-Systemarchivierer schreibt einen unkomprimierten PAX/TAR-Datenstrom in eine Pipe. Pro Komponente legt CrateRoost am Ziel nummerierte Teile von maximal 64 MiB an. Ein NAS bekommt dadurch wenige große Dateien. Auf dem Quellvolume entsteht kein Zwischenarchiv. Die Datenträger müssen nur am Mac eingebunden sein.

Beim Schreiben berechnet CrateRoost SHA-256 für jeden Teil und liest ihn am Ziel zur Prüfung zurück. Änderungen am Quellbestand werden über Inode, Dateityp, Modus, Größe und Zeitstempel geprüft. Vor der ersten Löschung werden alle Komponenten umbenannt und auf offene Dateien und Veränderungen geprüft. Beim Zurückholen wird jeder Teil vor dem Entpacken authentifiziert. Die temporären Installationsordner liegen direkt neben ihren endgültigen Pfaden. Die Freigabe der Pfade erfolgt per Umbenennung. Nach erfolgreicher Rückholung wird das bisherige Archiv abgebaut.

Der Zielort braucht Platz für das vollständige Archiv beziehungsweise die Installation. Liegen Quelle und Ziel **auf demselben Volume**, müssen dort während der Prüfung beide Fassungen Platz haben. Eine Verschiebung zwischen Archivorten kopiert die Teile direkt ohne Entpacken.

### Gemeinsam verknüpfte Dateien

Verweist ein Hardlink aus einem Paketbestandteil auf dieselbe Datei wie ein Eintrag außerhalb, legt CrateRoost vor dem Packen einen weiteren Hardlink in einem privaten Ordner neben dem Paketbestandteil an. Der Ordnername beginnt mit `.crateroost-links-`. Die Datei belegt ihren bisherigen Platz auf dem Quellvolume. Ihre Daten sind zusätzlich als Momentaufnahme im Archiv enthalten. Das NAS muss selbst keine Hardlinks unterstützen.

Beim Zurückholen verknüpft CrateRoost die Paketpfade mit der ursprünglichen Datei. Änderungen an dieser Datei, die während der Auslagerung über einen anderen Namen erfolgt sind, werden damit auch im Paket sichtbar. Ein anderer Name darf umbenannt oder entfernt werden. Ersetzt ein Programm seinen eigenen Verzeichniseintrag durch eine neue Datei, folgt das Paket weiterhin der ursprünglichen Datei. Die Wiederherstellung erfolgt an den bisherigen Installationspfaden auf dem ursprünglichen Volume. Fehlt der private Hardlink oder wurde er ersetzt, stoppt die Wiederherstellung und das Archiv bleibt erhalten. Nach erfolgreicher Wiederherstellung entfernt CrateRoost seine zusätzlichen Hardlinks.

## Eigene Pakete

**Paket hinzufügen → Ordner als Paket** erfasst einen zusammengehörigen Ordner am ursprünglichen Pfad. Für mehrere Komponenten und eigene Zielvorgaben dient **Rezept importieren**. Ein [Unity-Rezept](Recipes/unity-example.json) zeigt das Dateiformat.

| Feld | Bedeutung |
| --- | --- |
| `id`, `title` | Eindeutige Paketkennung und Anzeigename |
| `components` | Gemeinsam verwaltete bestehende Verzeichnisse auf der internen Platte. Ein App-Bundle gilt als Verzeichnis. |
| `archives` | Erlaubte Speicherarten aus `internalDisk`, `externalDisk` und `nas` |
| `archiveFolders` | Optionale Zuordnung einer Speicherart zu einer Liste absoluter Zielordner. Für diese Speicherart bietet die App ausschließlich die gelisteten Ordner an. |
| `externalInstall` | Erlaubt die Wiederherstellung auf einer externen APFS- oder HFS+-Platte für tatsächlich portable Pakete. Der interne Ursprung ist immer ein Installationsziel. |
| `externalFolders` | Optionale Liste erlaubter externer Basisordner. CrateRoost legt darunter `CrateRoost Installed/<id>/<index>/<Komponentenname>` an. |
| `scopeNote` | Optionaler Hinweis zum Umfang des Pakets in der Detailansicht |
| `closeApps` | Bundle-IDs der Anwendungen, die vor Auslagerung und Wiederherstellung beendet sein müssen |

Zulässige Ursprünge liegen unter `/Applications`, `~/Applications`, `~/Library/Application Support` sowie in Unterordnern von `~/CrateRoost Packages`, `~/Documents`, `~/Projects` und `~/Datasets`. Weitere Ursprünge sind auf die Pfade der Datenpaketregeln beschränkt. Importierte Rezepte enthalten Daten und führen keine Skripte aus. Gemeinsam genutzte Abhängigkeiten müssen separat verwaltet werden. CrateRoost lehnt überlappende Paketordner, fremde Dateieigentümer, eingehängte Dateisysteme innerhalb einer Komponente und Spezialdateien ab. Die Portabilität eines selbst definierten Pakets muss sein Autor prüfen. Die App startet ohne Administratorrechte.

## Unterbrechungen und Wiederherstellung

Die lokale Bibliothek mit den Prüfsummen liegt unter `~/Library/Application Support/CrateRoost`. Ein exklusiver Prozess-Lock schützt vor parallelen App-Instanzen. Nach einem Abbruch führt **Transfer fortsetzen** den gespeicherten Auftrag weiter. Ein unterbrochener Archivaufbau beginnt erneut am gewählten Ziel. Ein unvollständig entpackter Komponentenordner wird beim nächsten Versuch neu aufgebaut. Vorhandene fremde Installationsziele werden nicht überschrieben.

Ein Archiv enthält außerdem `receipt.json` und die nummerierten TAR-Teile. Für eine manuelle Wiederherstellung können die Teile einer Komponente in numerischer Reihenfolge in den macOS-Befehl `tar --mac-metadata -xpf -` gepiped werden. Dafür einen neuen leeren Zielordner verwenden und die SHA-256-Werte der Teile gegen eine vertrauenswürdige Kopie des Belegs prüfen. Ein Paketarchiv ist eine Datenkopie und enthält auch die in den Paketordnern gespeicherten vertraulichen Inhalte.

Geplante Funktionen stehen im [Backlog](BACKLOG.md).

## Bauen und prüfen

macOS 14 oder neuer, Xcode mit Swift 5.9 oder neuer. Es gibt keine externen Swift-Paketabhängigkeiten.

```sh
swift test
./scripts/build-app.sh
open dist/CrateRoost.app
```

Der lokale Build verwendet eine Ad-hoc-Signatur. Für einen signierten Build kann `CODE_SIGN_IDENTITY` gesetzt werden. Eine öffentliche Binärdistribution benötigt zusätzlich die passende Developer-ID und einen Notarisierungslauf.

Für den zusätzlichen Hardwaretest `ROOST_TEST_EXTERNAL` und `ROOST_TEST_NAS` auf beschreibbare Verzeichnisse auf den beiden eingebundenen Datenträgern setzen und `swift test` ausführen. Die Tests verwenden eigene temporäre Ordner. Ist VLC unter `/Applications/VLC.app` installiert, prüft ein zusätzlicher Test eine Kopie des Bundles über das NAS und die externe Platte einschließlich Codesignatur und Versionsaufruf. VLC dafür vor dem Test beenden.

MIT-Lizenz. Siehe [LICENSE](LICENSE).
