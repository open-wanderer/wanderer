# Hammerhead-Wegpunkte: lokaler Test (keine Veröffentlichung)

## Testbuild und Installation

Nur Backend, Web und Plugin aus demselben **kombinierten Git-Commit** testen.
Der lokale Testbund sollte den vollständigen Commit in `BUILD-INFO.txt`
enthalten, dazu `hammerhead/{plugin.json,plugin.wasm,icon.svg,icon_dark.svg}`,
dieses Dokument, `waypoint-send.gpx` und `SHA256SUMS`. Darin auch Toolversionen,
Plattform und die gegebenenfalls mitgelieferten, passenden Backend-/Web-Artefakte
angeben. Im entpackten Bund zuerst `sha256sum -c SHA256SUMS` ausführen. Ein
veröffentlichtes wanderer-Image ist kein Ersatz für das Backend oder Web aus
diesem Commit.

Falls Backend oder Web aus Quellcode gebaut werden: Den in `BUILD-INFO.txt`
angegebenen SHA in einem **neuen, sauberen Worktree** auschecken, mit
`git rev-parse HEAD` vergleichen und darin bauen. Getestete Werkzeuge:
Go 1.26.4, TinyGo 0.41.1, Node.js 22.23.4 und npm 10.9.9.

```sh
TEST_ROOT=$(mktemp -d)
make -C plugins/hammerhead build
(cd db && CGO_ENABLED=0 go build -trimpath -o "$TEST_ROOT/pocketbase" .)
(cd web && npm ci && npm run build)
mkdir -p "$TEST_ROOT/data/plugins" "$TEST_ROOT/uploads"
cp -a plugins/hammerhead/dist/hammerhead "$TEST_ROOT/data/plugins/"
ln -s "$PWD/db/templates" "$TEST_ROOT/templates"
```

Bei einem vorgebauten Plugin stattdessen den geprüften `hammerhead`-Ordner aus
dem Bund kopieren. Falls `/data/plugins` auf dem Rechner existiert, diesen
**nicht** ändern: Das Backend bevorzugt diesen Pfad. Dann in einer isolierten
VM bzw. mit getrennten Containern und ausschließlich Test-Volumes testen.

Beispiel für den isolierten Start aus dem Test-Worktree. Vorher freie Ports
wählen; bei einer Änderung auch URLs und Bind-Adressen unten angleichen.

```sh
export ORIGIN=http://127.0.0.1:24173 MEILI_URL=http://127.0.0.1:24171
export PUBLIC_POCKETBASE_URL=http://127.0.0.1:24172 UPLOAD_FOLDER="$TEST_ROOT/uploads"
export MEILI_MASTER_KEY="$(openssl rand -hex 24)"
export POCKETBASE_ENCRYPTION_KEY="$(openssl rand -hex 16)"
export POCKETBASE_PROXY_SECRET="$(openssl rand -hex 24)"
SEARCH="waypoint-test-$(basename "$TEST_ROOT" | tr '[:upper:]' '[:lower:]')"
docker run --rm --detach --name "$SEARCH" -p 127.0.0.1:24171:7700 \
  -e MEILI_MASTER_KEY -e MEILI_NO_ANALYTICS=true getmeili/meilisearch:v1.36.0
# Nach erfolgreichem curl --fail "$MEILI_URL/health":
(cd "$TEST_ROOT" && exec ./pocketbase serve --http=127.0.0.1:24172 --dir="$TEST_ROOT/pb_data") &
DB_PID=$!
# Nach erfolgreichem curl --fail "$PUBLIC_POCKETBASE_URL/api/health":
(cd web && HOST=127.0.0.1 PORT=24173 exec node server.js) &
WEB_PID=$!
```

Danach nur die beiden Testprozesse (`kill "$WEB_PID" "$DB_PID"`) und den
Testcontainer (`docker stop "$SEARCH"`) beenden.

## Manueller Vergleich

1. Vorher vorhandene Testdaten sichern. Einen getrennten wanderer-Testbenutzer,
   ein separates Hammerhead-Testkonto mit entbehrlichen Routen und einen Karoo 3
   verwenden, der mit diesem Testkonto synchronisiert. Keine Produktions-Volumes
   oder Konto-Zugangsdaten im Testbund ablegen. Unter **Einstellungen → Plugins**
   Hammerhead 0.2.0 verbinden und aktivieren. Das Aktivieren kann auf `dev` bereits
   einen Import starten; warten, bis er beendet ist. **Sync now** in wanderer
   startet einen Import und ist nicht die Karoo-Gerätesynchronisation.
2. Zwei Kopien von `waypoint-send.gpx` mit unterschiedlichen Tracknamen
   (`<trk><name>`, z. B. `WP-Test A – ohne` und `WP-Test B – mit`, jeweils mit
   Datumszusatz) als eigene private Routen importieren. Die `<wpt>`-Zeilen
   beim Kopieren unverändert lassen.
   Bei beiden im Editor `Quelle löschen` **löschen**, `Wasser alt` in
   **Wasser umbenannt** umbenennen und nahe dem Trackende einen neuen Wegpunkt
   **Wasser neu** setzen (ca. `48.14500, 11.57850`). Für beide aktuellen Punkte
   den **Wasserhahn** (`faucet`, nicht das Wellensymbol) auswählen; erwartet ist
   der native POI-Typ `water`.
   Speichern, die Route erneut öffnen und beide aktuellen Namen prüfen.
   Trackgeometrie nicht bearbeiten und die Quell-GPX nicht ersetzen oder erneut
   hochladen: Die alten `wpt`-Einträge sollen in der gespeicherten GPX bleiben.
3. Route A unter **Senden an … → Hammerhead** einmal mit der Voreinstellung
   **Nur Route** senden. Route B einmal mit **Route mit Wegpunkten** senden.
   Für A ist nach erfolgreichem Upload kein Ziel-Link erforderlich. Wenn das
   Ziel für B keine nutzbare Routen-ID liefert, wird kein Wegpunkt geschrieben.
   Im Dashboard die beiden richtigen neuen Routen öffnen. Erwartung: A enthält
   keinen der Testpunkte; B enthält **Wasser umbenannt** und **Wasser neu**
   als Routen-POIs, aber weder **Wasser alt** noch **Quelle löschen**. Sind keine
   zwei unterschiedlichen Zielrouten sichtbar, nicht erneut hochladen, sondern
   das Testergebnis als unbestätigt notieren.
4. Den Karoo 3 mit dem Testkonto synchronisieren und **beide** Routen auf dem
   Gerät öffnen. Präsenz und tatsächliche angezeigte Namen mit dem Dashboard
   vergleichen. Vor einem etwaigen erneuten Senden für A und B getrennt
   protokollieren: Status in wanderer, Wegpunktzahlen (angefordert, übertragen,
   nicht übertragen, unbestätigt) und Ziel-Link bzw. Ziel-ID, soweit angezeigt.
   Daneben die tatsächlich sichtbaren Punkte und Namen im Dashboard und auf dem
   Karoo notieren (inkl. Firmware). Ein erfolgreicher Web-Status beweist keinen
   Geräteempfang.
5. Bei **teilweise übertragen** oder **unklar** Dashboard-Route, Punkte und
   gegebenenfalls die verlinkte Zielroute prüfen. Sie kann bereits existieren,
   auch wenn Wegpunkte fehlen. **Nicht erneut senden, bevor der Zielzustand
   geprüft wurde**; sonst kann eine zweite Route entstehen. Keine Test-Fehler
   durch wiederholtes Hochladen provozieren. Danach nur die entbehrlichen
   Testdaten löschen.

Die Meldung zur belegten Plugin-Verbindung lässt sich separat und ohne
echte Kontoanfragen in den lokalen Tests prüfen. Nicht durch erneutes Senden
von A oder B versuchen, den Konflikt auszulösen.

Die automatisierten Prüfungen verwenden synthetische Dashboard-Antworten.
Dieser Ablauf ist noch kein Nachweis für eine reale Dashboard- oder
Karoo-Übertragung.
