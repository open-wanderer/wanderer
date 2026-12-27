import { addProtocol } from "maplibre-gl";
import { Protocol } from "pmtiles";

// Lets custom styles and terrain sources read tiles straight from a PMTiles
// archive on a static file server, with URLs of the form pmtiles://https://...
// The metadata carries the attribution that the map has to show.
addProtocol("pmtiles", new Protocol({ metadata: true }).tile);
