import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/util/export/gpx_export.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:xml/xml.dart';

const _head =
    '<?xml version="1.0" encoding="UTF-16"?>'
    '<gpx version="1.1" creator="watch" '
    'xmlns="http://www.topografix.com/GPX/1/1" '
    'xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">';

String _point(double lat, double lon, {String inner = ''}) =>
    '<trkpt lat="$lat" lon="$lon">$inner</trkpt>';

String _track(List<String> segments, {String head = _head}) =>
    '$head<trk><name>Old</name>'
    '${segments.map((s) => '<trkseg>$s</trkseg>').join()}</trk></gpx>';

XmlElement _export(
  String gpx, {
  String name = 'Hike',
  DateTime? date,
  List<ExportWaypoint> waypoints = const [],
}) => XmlDocument.parse(
  buildExportGpx(
    GpxExportInput(
      gpx: gpx,
      name: name,
      description: 'A & B',
      author: 'anna',
      date: date,
      category: 'Hiking',
      location: 'Banff',
      waypoints: waypoints,
    ),
  ),
).rootElement;

List<String> _names(XmlElement element) => [
  for (final child in element.childElements) child.name.local,
];

void main() {
  final line = _point(1, 2) + _point(3, 4);

  test('adds the details of the trail in the order of the schema', () {
    final root = _export(_track([line]), date: DateTime.utc(2026, 8, 8, 9));
    final metadata = root.getElement('metadata')!;
    expect(_names(root), ['metadata', 'trk']);
    expect(_names(metadata), ['name', 'desc', 'author', 'time', 'keywords']);
    expect(metadata.getElement('desc')!.innerText, 'A & B');
    expect(metadata.getElement('author')!.innerText, 'anna');
    expect(metadata.getElement('time')!.innerText, '2026-08-08T09:00:00.000Z');
    expect(metadata.getElement('keywords')!.innerText, 'Hiking, Banff');
    expect(root.getElement('trk')!.getElement('name')!.innerText, 'Hike');
  });

  test('a date without a time stays on its day', () {
    final root = _export(_track([line]), date: DateTime(2026, 8, 8));
    expect(
      root.getElement('metadata')!.getElement('time')!.innerText,
      '2026-08-08T00:00:00.000Z',
    );
  });

  test('removes an email address stored in the file', () {
    final root = _export(
      '$_head<metadata><author><name>x</name>'
      '<email id="anna" domain="example.com"/></author>'
      '<bounds minlat="1" minlon="1" maxlat="2" maxlon="2"/></metadata>'
      '<trk><trkseg>$line</trkseg></trk></gpx>',
    );
    expect(root.toXmlString(), isNot(contains('example.com')));
    expect(_names(root.getElement('metadata')!), [
      'name',
      'desc',
      'author',
      'keywords',
      'bounds',
    ]);
  });

  test('keeps heights, times and heart rates, and says UTF-8', () {
    const inner =
        '<ele>12.5</ele><time>2026-08-08T09:00:00Z</time><extensions>'
        '<gpxtpx:TrackPointExtension><gpxtpx:hr>142</gpxtpx:hr>'
        '</gpxtpx:TrackPointExtension></extensions>';
    final gpx = buildExportGpx(
      GpxExportInput(
        gpx: _track([_point(1, 2, inner: inner) + _point(3, 4)]),
        name: 'Hike',
      ),
    );
    expect(gpx, contains(inner));
    expect(gpx, startsWith('<?xml version="1.0" encoding="UTF-8"?>'));
  });

  test('adds waypoints before the track, and updates stored ones', () {
    final root = _export(
      '$_head<wpt lat="5.0" lon="6"><ele>7</ele><name>old</name>'
      '<sym>x</sym></wpt><trk><trkseg>$line</trkseg></trk></gpx>',
      waypoints: [
        (lat: 5, lon: 6, name: 'Hut', description: 'Tea', icon: 'house'),
        (lat: 8, lon: 9, name: 'Peak', description: '', icon: 'flag'),
      ],
    );
    expect(_names(root), ['metadata', 'wpt', 'wpt', 'trk']);
    final [hut, peak] = root.findElements('wpt').toList();
    expect(_names(hut), ['ele', 'name', 'desc', 'sym']);
    expect(hut.getElement('name')!.innerText, 'Hut');
    expect(_names(peak), ['name', 'sym']);
    expect(peak.getAttribute('lat'), '8.0');
  });

  test('joins legs that meet, and the app splits them again', () {
    final legs = [
      _point(1, 1) + _point(2, 2),
      _point(2, 2) + _point(3, 3),
      // A pause: starts somewhere else.
      _point(5, 5) + _point(6, 6),
    ];
    final root = _export(_track(legs));
    final segments = root.getElement('trk')!.findElements('trkseg').toList();
    expect([for (final s in segments) s.findElements('trkpt').length], [3, 2]);
    final trail = parseGpxSafely(root.toXmlString());
    expect(trail.trks.single.trksegs, hasLength(3));
  });

  test('reads GPX 1.0 and files with a prefix', () {
    final old = _export(
      _track(
        [line],
        head:
            '<gpx version="1.0" creator="x" '
            'xmlns="http://www.topografix.com/GPX/1/0">',
      ),
    );
    expect(old.getAttribute('version'), '1.1');
    expect(old.getAttribute('xmlns'), 'http://www.topografix.com/GPX/1/1');
    expect(old.findAllElements('trkpt'), hasLength(2));

    final prefixed = _export(
      '<g:gpx version="1.1" creator="x" '
      'xmlns:g="http://www.topografix.com/GPX/1/1"><g:trk><g:trkseg>'
      '<g:trkpt lat="1" lon="2"/></g:trkseg></g:trk></g:gpx>',
    );
    expect(prefixed.toXmlString(), contains('<g:metadata><g:name>Hike'));
  });

  test('drops characters XML does not allow', () {
    final root = _export(_track([line]), name: 'a\u0000b<c>');
    expect(root.getElement('metadata')!.getElement('name')!.innerText, 'ab<c>');
  });

  test('refuses what is not GPX', () {
    expect(() => _export('<html></html>'), throwsFormatException);
    expect(() => _export('nothing'), throwsA(anything));
  });

  group('GeoJSON', () {
    List<dynamic> features(String gpx) =>
        jsonDecode(gpxToGeoJson(gpx))['features'];

    test('has the line with heights and times, and the waypoints', () {
      final result = features(
        '$_head<wpt lat="5" lon="6"><name>Hut</name></wpt>'
        '<trk><name>Hike</name><trkseg>'
        '${_point(1, 2, inner: '<ele>9</ele><time>t1</time>')}'
        '${_point(3, 4)}</trkseg></trk></gpx>',
      );
      expect(result, [
        {
          'type': 'Feature',
          'properties': {
            'name': 'Hike',
            'coordinateProperties': {
              'times': ['t1', null],
            },
          },
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [2, 1, 9],
              [4, 3],
            ],
          },
        },
        {
          'type': 'Feature',
          'properties': {'name': 'Hut'},
          'geometry': {
            'type': 'Point',
            'coordinates': [6, 5],
          },
        },
      ]);
    });

    test('has one part per segment, without those too short for a line', () {
      final result = features(_track([line, _point(9, 9), line]));
      expect(result.single['geometry']['type'], 'MultiLineString');
      expect(result.single['geometry']['coordinates'], hasLength(2));
    });
  });

  test('CSV quotes what would break the table', () {
    expect(
      toCsv([
        ['2026-08-08', 'plain'],
        ['2026-08-09', 'a, "b"\nc'],
      ]),
      '2026-08-08,plain\r\n2026-08-09,"a, ""b""\nc"\r\n',
    );
  });

  test('file names are safe', () {
    expect(exportFileName('Lake / Hut: 5"'), 'Lake Hut 5');
    expect(exportFileName('../..'), 'trail');
    expect(
      exportFileName('Zugspitze über Höllental'),
      'Zugspitze über Höllental',
    );
    expect(utf8.encode(exportFileName('🏔' * 200)).length, lessThan(250));
  });
}
