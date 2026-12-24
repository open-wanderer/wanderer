import { addProtocol } from "maplibre-gl";
import { Protocol } from "pmtiles";

// Lets custom styles and terrain sources read tiles straight from a PMTiles
// archive on a static file server, with URLs of the form pmtiles://https://...
addProtocol("pmtiles", new Protocol().tile);
