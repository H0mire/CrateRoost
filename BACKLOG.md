# Backlog

## Ausgelagerte Apps über Spotlight starten

**Status** · Geplant

Eine ausgelagerte App oder ein Spiel bleibt auf dem Mac unter dem gewohnten Namen auffindbar. Wer den Eintrag startet, erhält vor der Übertragung eine Größen- und Zeitangabe. Nach Bestätigung holt CrateRoost das vollständige Paket an einen zulässigen Installationsort zurück und startet die gewünschte App.

### Ablauf und Abnahme

1. **Auffindbarkeit.** Nach dem Auslagern ist ein lokaler Starteintrag mit Namen und erkennbarem Symbol in Spotlight auffindbar. Ein Test über Finder und Launch Services prüft, welches Programm tatsächlich geöffnet wird. Beim regulären Start eines installierten Pakets öffnet sich die Original-App.
2. **Konkreter Dialog.** Vor dem ersten gelesenen Archivteil zeigt der Dialog App- oder Spielname, Archivquelle, Zielort, zu übertragende GB, benötigten freien Zielplatz und geschätzte Gesamtdauer. Aktionen heißen **Laden und starten** und **Abbrechen**.
3. **Erfahrungswerte.** CrateRoost speichert lokal die Datenmenge und Laufzeit abgeschlossener Wiederherstellungen. Die Schätzung verwendet vergleichbare Transfers derselben Quelle und Zielklasse und berücksichtigt das Prüfen und Entpacken. Fehlen ausreichend vergleichbare Messungen, zeigt der Dialog „Noch keine verlässliche Schätzung“. Im Transfer aktualisiert sich die Restzeit anhand des gemessenen Fortschritts.
4. **Ein Transfer pro Paket.** Weitere Startversuche während des Ladens zeigen den bestehenden Fortschritt. Bei Abbruch, fehlendem Volume, zu wenig Speicher oder beschädigtem Archiv bleibt der Starteintrag für einen weiteren Versuch nutzbar.
5. **Start nach Abschluss.** Erst nach erfolgreicher Integritätsprüfung und Freigabe sämtlicher Paketkomponenten öffnet CrateRoost das im Rezept hinterlegte App-Bundle über Launch Services. Auch bei mehreren Startversuchen öffnet es sich genau einmal. Ein fehlgeschlagener Programmstart lässt sich ohne erneute Übertragung wiederholen.
6. **Prüfung auf einem Mac.** Den Ablauf mit einer portablen App und einem Paket mit festem Installationspfad über das NAS testen. Spotlight-Neuindexierung, Neustart bei ausgelagertem Paket, getrennte Freigabe, doppelte Startanforderung und Abbruch während der Rückholung gehören zur Abnahme.

### Technische Klärung

Einen signierten lokalen Starter mit eigener Identität und paketbezogener Zuordnung gegen das Verhalten von Spotlight und Launch Services prüfen. Der Starter darf die Bundle-ID der Original-App, bestehende Dokumentzuordnungen und den für die Wiederherstellung reservierten Originalpfad nicht beanspruchen. Das Rezept braucht einen eindeutigen relativen Pfad zum startbaren Bundle, auch bei Paketen mit mehreren Anwendungen.
