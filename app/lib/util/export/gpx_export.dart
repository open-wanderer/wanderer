import 'dart:convert';

import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/route_anchor_marks.dart';
import 'package:xml/xml.dart';

/// A waypoint as it goes into the file.
typedef ExportWaypoint = ({
  double lat,
  double lon,
  String? name,
  String? description,
  String icon,
});

/// What an exported file says about a trail. Holds plain values only, so it
/// can be sent to an isolate.
///
/// There is no field for the author's email: exported files get passed on.
class GpxExportInput {
  final String gpx;
  final String name;
  final String description;
  final String? author;
  final DateTime? date;
  final String? category;
  final String? location;
  final List<ExportWaypoint> waypoints;

  const GpxExportInput({
    required this.gpx,
    required this.name,
    this.description = '',
    this.author,
    this.date,
    this.category,
    this.location,
    this.waypoints = const [],
  });
}

// The element order of the GPX 1.1 schema.
const _metadataOrder = [
  'name',
  'desc',
  'author',
  'copyright',
  'link',
  'time',
  'keywords',
  'bounds',
  'extensions',
];
const _waypointOrder = [
  'ele',
  'time',
  'magvar',
  'geoidheight',
  'name',
  'cmt',
  'desc',
  'src',
  'link',
  'sym',
  'type',
];

/// The stored GPX of a trail with the trail's details and waypoints added.
///
/// The stored document is edited rather than written anew, which keeps data
/// the app does not know, such as heart rates. Throws when there is no
/// readable GPX.
String buildExportGpx(GpxExportInput input) {
  final document = _parse(input.gpx);
  final root = document.rootElement;

  final metadata =
      _child(root, 'metadata') ?? _insert(root, 'metadata', const ['metadata']);
  _set(metadata, 'name', input.name, _metadataOrder);
  _set(metadata, 'desc', input.description, _metadataOrder);
  // The stored one may contain an email address.
  _remove(metadata, 'author');
  if (input.author case final author? when author.isNotEmpty) {
    _set(_insert(metadata, 'author', _metadataOrder), 'name', author, const [
      'name',
    ]);
  }
  if (input.date case final date?) {
    _set(metadata, 'time', _utc(date).toIso8601String(), _metadataOrder);
  }
  _set(
    metadata,
    'keywords',
    [
      for (final keyword in [input.category, input.location])
        if (keyword != null && keyword.isNotEmpty) keyword,
    ].join(', '),
    _metadataOrder,
  );

  if (_child(root, 'trk') case final track?) {
    _set(track, 'name', input.name, const ['name']);
  }

  for (final waypoint in input.waypoints) {
    final element =
        _children(root, 'wpt').where((wpt) {
                return _number(wpt, 'lat') == waypoint.lat &&
                    _number(wpt, 'lon') == waypoint.lon;
              }).firstOrNull ??
              _insert(root, 'wpt', const ['metadata', 'wpt'])
          ..setAttribute('lat', '${waypoint.lat}')
          ..setAttribute('lon', '${waypoint.lon}');
    _set(element, 'name', waypoint.name ?? '', _waypointOrder);
    _set(element, 'desc', waypoint.description ?? '', _waypointOrder);
    _set(element, 'sym', waypoint.icon, _waypointOrder);
  }

  _joinLegs(root);
  return document.toXmlString();
}

/// A date without a time stays on its day, whatever the time zone.
DateTime _utc(DateTime date) =>
    !date.isUtc && date == DateTime(date.year, date.month, date.day)
    ? DateTime.utc(date.year, date.month, date.day)
    : date.toUtc();

XmlDocument _parse(String gpx) {
  XmlDocument document;
  try {
    document = XmlDocument.parse(gpx.replaceFirst('\uFEFF', ''));
  } on XmlException {
    // The app's own reader copes with more than a strict parser.
    document = XmlDocument.parse(serializeGpxToXml(parseGpxSafely(gpx)));
  }
  // GPX 1.0 has no <metadata>, and names some elements differently.
  if (document.rootElement.getAttribute('version') == '1.0') {
    document = XmlDocument.parse(
      serializeGpxToXml(parseGpxSafely(gpx)..version = '1.1'),
    );
  }
  if (document.rootElement.name.local != 'gpx') {
    throw const FormatException('Not a GPX document');
  }
  // The app's own writer leaves the namespace out, which strict readers need.
  final root = document.rootElement;
  if (root.name.prefix == null && root.getAttribute('xmlns') == null) {
    root.setAttribute('xmlns', 'http://www.topografix.com/GPX/1/1');
  }
  // The file is written as UTF-8, whatever it was read as.
  document.declaration?.setAttribute('encoding', 'UTF-8');
  return document;
}

/// Joins the legs of a drawn route into one segment and marks where they met,
/// as the web does when it exports. Garmin devices show a track with several
/// segments one segment at a time.
void _joinLegs(XmlElement root) {
  var marked = false;
  for (final track in _children(root, 'trk')) {
    XmlElement? current;
    for (final segment in _children(track, 'trkseg').toList()) {
      final points = _children(segment, 'trkpt').toList();
      if (points.isEmpty) continue;
      final last = current == null
          ? null
          : _children(current, 'trkpt').lastOrNull;
      if (last == null ||
          _child(current!, 'extensions') != null ||
          _child(segment, 'extensions') != null ||
          _number(last, 'lat') != _number(points.first, 'lat') ||
          _number(last, 'lon') != _number(points.first, 'lon')) {
        current = segment;
        continue;
      }
      final extensions =
          _child(last, 'extensions') ?? _insert(last, 'extensions', const []);
      final [prefix, local] = routeAnchorExtension.split(':');
      extensions.children.add(XmlElement(XmlName(local, prefix)));
      for (final point in points.skip(1)) {
        point.remove();
        current.children.add(point);
      }
      segment.remove();
      marked = true;
    }
  }
  if (marked) root.setAttribute('xmlns:wanderer', routeAnchorNamespace);
}

Iterable<XmlElement> _children(XmlElement parent, String name) =>
    parent.childElements.where((child) => child.name.local == name);

XmlElement? _child(XmlElement parent, String name) =>
    _children(parent, name).firstOrNull;

double? _number(XmlElement element, String attribute) =>
    double.tryParse(element.getAttribute(attribute)?.trim() ?? '');

void _remove(XmlElement parent, String name) {
  for (final child in _children(parent, name).toList()) {
    child.remove();
  }
}

/// Adds a child behind those that [order] puts before it, or as the last one
/// when [order] does not know it.
XmlElement _insert(XmlElement parent, String name, List<String> order) {
  final element = XmlElement(XmlName(name, parent.name.prefix));
  final position = order.indexOf(name);
  if (position < 0) {
    parent.children.add(element);
    return element;
  }
  final before = order.sublist(0, position + 1);
  final index = parent.children.lastIndexWhere(
    (node) => node is XmlElement && before.contains(node.name.local),
  );
  parent.children.insert(index + 1, element);
  return element;
}

/// Characters that XML does not allow, not even escaped.
final _forbidden = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]');

/// Sets the text of a child. An empty [text] removes the child.
void _set(XmlElement parent, String name, String text, List<String> order) {
  if (text.isEmpty) return _remove(parent, name);
  final element = _child(parent, name) ?? _insert(parent, name, order);
  element.innerText = text.replaceAll(_forbidden, '');
}

/// The tracks, routes and waypoints of [gpx] as a GeoJSON feature collection.
String gpxToGeoJson(String gpx) {
  final root = XmlDocument.parse(gpx).rootElement;

  Map<String, Object?> properties(XmlElement element) => {
    for (final name in const ['name', 'desc', 'sym', 'type'])
      if (_child(element, name)?.innerText case final text?
          when text.isNotEmpty)
        name: text,
  };

  final features = <Map<String, Object?>>[];
  void add(Map<String, Object?> properties, String type, Object? coordinates) =>
      features.add({
        'type': 'Feature',
        'properties': properties,
        'geometry': {'type': type, 'coordinates': coordinates},
      });

  void addLine(XmlElement element, List<List<XmlElement>> parts) {
    final coordinates = <List<List<double>>>[];
    final times = <List<String?>>[];
    for (final part in parts) {
      final positions = <List<double>>[];
      final partTimes = <String?>[];
      for (final point in part) {
        final position = _position(point);
        if (position == null) continue;
        positions.add(position);
        partTimes.add(_child(point, 'time')?.innerText.trim());
      }
      // A line needs two positions.
      if (positions.length < 2) continue;
      coordinates.add(positions);
      times.add(partTimes);
    }
    if (coordinates.isEmpty) return;
    final single = coordinates.length == 1;
    final hasTimes = times.any((part) => part.any((time) => time != null));
    add(
      {
        ...properties(element),
        if (hasTimes)
          'coordinateProperties': {'times': single ? times.single : times},
      },
      single ? 'LineString' : 'MultiLineString',
      single ? coordinates.single : coordinates,
    );
  }

  for (final track in _children(root, 'trk')) {
    addLine(track, [
      for (final segment in _children(track, 'trkseg'))
        _children(segment, 'trkpt').toList(),
    ]);
  }
  for (final route in _children(root, 'rte')) {
    addLine(route, [_children(route, 'rtept').toList()]);
  }
  for (final waypoint in _children(root, 'wpt')) {
    if (_position(waypoint) case final position?) {
      add(properties(waypoint), 'Point', position);
    }
  }
  return jsonEncode({'type': 'FeatureCollection', 'features': features});
}

/// Longitude, latitude and the height if there is one, or null without a
/// usable position.
List<double>? _position(XmlElement point) {
  final lat = _number(point, 'lat');
  final lon = _number(point, 'lon');
  if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) return null;
  final height = double.tryParse(_child(point, 'ele')?.innerText.trim() ?? '');
  return [lon, lat, if (height != null && height.isFinite) height];
}

/// [rows] as CSV. Quoted where a comma, quote or line break would otherwise
/// break the table.
String toCsv(Iterable<List<String>> rows) {
  String field(String value) => value.contains(RegExp('[",\r\n]'))
      ? '"${value.replaceAll('"', '""')}"'
      : value;
  return [for (final row in rows) '${row.map(field).join(',')}\r\n'].join();
}

/// [name] without what file systems reject, or 'trail' if nothing is left.
String exportFileName(String name) {
  final cleaned = name
      .replaceAll(RegExp(r'[\x00-\x1F\x7F/\\:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      // No hidden files, and Windows rejects a dot at the end.
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  // File systems count bytes, and a character has up to four.
  final short = String.fromCharCodes(cleaned.runes.take(50)).trim();
  return short.isEmpty ? 'trail' : short;
}
