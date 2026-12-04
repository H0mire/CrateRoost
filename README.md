# CrateRoost

CrateRoost ist eine native macOS-App zum Auslagern zusammengehöriger Programme und Abhängigkeiten. Ein Rezept benennt die verwalteten Ordner und die erlaubten Archiv- und Installationsorte. CrateRoost zeigt diese Vorgaben in SwiftUI an und prüft sie vor jedem Transfer erneut.

## Mitgelieferte Pakete

Beim Start erkennt CrateRoost installierte Unity-Hub-Versionen und die folgenden Anwendungen in `/Applications`. Für die sechs App-Rezepte prüft es Bundle-ID und ausführbare Datei. Bereits registrierte und ausgelagerte Pakete behalten ihre Zuordnung.

| Paket | Umfang | Installationsziel beim Zurückholen |
| --- | --- | --- |
| Android Studio | IDE mit eingebetteter Java-Laufzeit und mitgelieferten Plugins. Separate SDKs, Emulatoren und Projekte bleiben lokal. | Originalpfad |
| 3D Slicer | Programm und im Bundle installierte Module und Erweiterungen | Originalpfad |
| GIMP | Editor mit mitgelieferten Bibliotheken und Werkzeugen | Originalpfad |
| OBS Studio | Programm mit eingebetteten Plug-ins und Frameworks. Profile, Szenensammlungen und Aufnahmen außerhalb der App bleiben lokal. | Originalpfad |
| VLC | Player einschließlich Codecs und Plug-ins | Originalpfad oder externe APFS-/HFS+-Platte |
| IINA | Player einschließlich eingebetteter Wiedergabebibliotheken | Originalpfad |

Die sechs Rezepte verwalten jeweils das vollständige App-Bundle. Einstellungen, Arbeitsdateien und Caches außerhalb dieser Bundles bleiben an ihrem Speicherort.

## Unity auslagern

1. Unity Editor und Unity Hub beenden.
2. In CrateRoost die installierte Editorversion auswählen. Der Versionsordner umfasst Editor, Hub-Metadaten und die installierten Build-Module einschließlich eingebetteter SDKs. Die aufklappbare Modulliste stammt aus der Auswahl in `modules.json`.
3. **NAS** auswählen und einen Ordner auf der eingebundenen Freigabe bestätigen. Nach Übertragung und Prüfung gibt CrateRoost den lokalen Versionsordner frei.
4. Zum Weiterarbeiten das Archivvolume verbinden und **Paket wiederherstellen** wählen. Unity erhält seinen ursprünglichen Hub-Pfad. Projekte, gemeinsam genutzte Programme, Hub und Lizenzen liegen außerhalb dieses Rezepts.

## Datenübertragung und Platzbedarf

Der macOS-Systemarchivierer schreibt einen unkomprimierten PAX/TAR-Datenstrom in eine Pipe. Pro Komponente legt CrateRoost am Ziel nummerierte Teile von maximal 64 MiB an. Ein NAS bekommt dadurch wenige große Dateien. Auf dem Quellvolume entsteht kein Zwischenarchiv. Die Datenträger müssen nur am Mac eingebunden sein.

Beim Schreiben berechnet CrateRoost SHA-256 für jeden Teil und liest ihn am Ziel zur Prüfung zurück. Änderungen am Quellbestand werden über Inode, Dateityp, Modus, Größe und Zeitstempel geprüft. Vor der ersten Löschung werden alle Komponenten umbenannt und auf offene Dateien und Veränderungen geprüft. Beim Zurückholen wird jeder Teil vor dem Entpacken authentifiziert. Die temporären Installationsordner liegen direkt neben ihren endgültigen Pfaden. Die Freigabe der Pfade erfolgt per Umbenennung. Nach erfolgreicher Rückholung wird das bisherige Archiv abgebaut.

Der Zielort braucht Platz für das vollständige Archiv beziehungsweise die Installation. Liegen Quelle und Ziel **auf demselben Volume**, müssen dort während der Prüfung beide Fassungen Platz haben. Eine Verschiebung zwischen Archivorten kopiert die Teile direkt ohne Entpacken.

## Eigene Pakete

Ein [Unity-Rezept](Recipes/unity-example.json) zeigt das Dateiformat. Weitere Pakete lassen sich über **Rezept importieren** hinzufügen.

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

Zulässige Ursprünge liegen unter `/Applications`, `~/Applications`, `~/Library/Application Support` und `~/CrateRoost Packages`. Importierte Rezepte enthalten Daten und führen keine Skripte aus. Gemeinsam genutzte Abhängigkeiten müssen separat verwaltet werden. CrateRoost lehnt überlappende Paketordner, fremde Dateieigentümer, eingehängte Dateisysteme innerhalb einer Komponente, Spezialdateien und nach außen reichende Hardlinks ab. Die Portabilität eines selbst definierten Pakets muss sein Autor prüfen. Die App startet ohne Administratorrechte.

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
