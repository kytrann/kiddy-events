// Imports upcoming events for children and families from the Danish public
// libraries into assets/events/dk_events.json, which the app bundles.
//
// Most municipal libraries run the shared library CMS (DPL CMS), which
// publishes its events as public JSON at /api/v1/events. Each event has a
// short description, picture, link, audience ("Børn", "Familier") and age
// tags ("Børn 3-5 år"). Venue addresses are turned into map positions with
// OpenStreetMap's Nominatim, one request per second as its policy asks, and
// cached in tool/.cache/geocode.json.
//
// Run:  dart run tool/import_library_events.dart
// Events go stale, so rerun this often (in production: a daily backend job).

import 'dart:convert';
import 'dart:io';

const _ua = 'kids-places-prototype/0.1 (event import script)';

/// Output folder: the app's bundled copy by default; the daily job sets
/// EVENTS_OUT=docs to publish the files with GitHub Pages.
final _outDir = Platform.environment['EVENTS_OUT'] ?? 'assets/events';

/// City id → the city's library website. Silkeborg and Sønderborg aren't
/// on the shared library CMS (no public event feed found).
const sources = {
  'copenhagen': 'bibliotek.kk.dk',
  'aarhus': 'www.aakb.dk',
  'odense': 'www.odensebib.dk',
  'aalborg': 'www.aalborgbibliotekerne.dk',
  'esbjerg': 'www.esbjergbibliotek.dk',
  'randers': 'www.randersbib.dk',
  'kolding': 'koldingbib.dk',
  'horsens': 'horsensbibliotek.dk',
  'vejle': 'vejlebib.dk',
  'roskilde': 'www.roskildebib.dk',
  'herning': 'www.herningbib.dk',
  'naestved': 'www.naesbib.dk',
  'fredericia': 'fredericiabib.dk',
  'viborg': 'viborgbib.dk',
  'koge': 'www.koegebib.dk',
  'holstebro': 'www.holstebrobibliotek.dk',
  'helsingor': 'helsbib.dk',
  'hillerod': 'hilbib.dk',
  'svendborg': 'svendborgbibliotek.dk',
};

/// How far ahead to import, and at most how many events per city.
const _days = 120;
const _perCity = 80;

final _geoCache = File('tool/.cache/geocode.json');

Future<String> _get(Uri uri) async {
  for (var attempt = 1; ; attempt++) {
    final client = HttpClient()
      ..userAgent = _ua
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(uri);
      req.followRedirects = true;
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) return body;
      throw HttpException('HTTP ${res.statusCode}');
    } catch (e) {
      if (attempt == 3) rethrow;
      await Future<void>.delayed(Duration(seconds: 3 * attempt));
    } finally {
      client.close();
    }
  }
}

bool _forKids(Map<String, dynamic> e) {
  final aud = (e['audiences'] as List? ?? []).cast<String>();
  final tags = (e['tags'] as List? ?? []).cast<String>();
  return aud.any(const {'Børn', 'Familier', 'Forældre'}.contains) ||
      tags.any(
        (t) => t.startsWith('Børn') || t.toLowerCase().contains('famil'),
      );
}

/// Ages from tags and title like "Børn 3-5 år" or "for 0-2-årige".
(int, int)? _ages(Map<String, dynamic> e) {
  final text = [
    ...(e['tags'] as List? ?? []).cast<String>(),
    e['title'] as String? ?? '',
  ].join(' | ');
  int? lo, hi;
  for (final m in RegExp(
    r'(\d{1,2})\s*[-–]\s*(\d{1,2})\s*[-–]?\s*år',
  ).allMatches(text)) {
    final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
    if (a > b || b > 18) continue;
    lo = lo == null || a < lo ? a : lo;
    hi = hi == null || b > hi ? b : hi;
  }
  return lo == null ? null : (lo, hi!);
}

String _clean(String s) => s
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Future<void> main() async {
  final geo = _geoCache.existsSync()
      ? (jsonDecode(_geoCache.readAsStringSync()) as Map)
            .cast<String, dynamic>()
      : <String, dynamic>{};
  final now = DateTime.now();
  final until = now.add(const Duration(days: _days));
  final out = <Map<String, dynamic>>[];
  final failed = <String>[];

  for (final MapEntry(key: city, value: host) in sources.entries) {
    List<Map<String, dynamic>> all;
    try {
      final body = await _get(
        Uri.https(host, '/api/v1/events', {'_format': 'json'}),
      );
      all = (jsonDecode(body) as List).cast<Map<String, dynamic>>();
    } catch (e) {
      stderr.writeln('$city ($host) failed: $e');
      failed.add(city);
      continue;
    }
    final picked = <Map<String, dynamic>>[];
    for (final e in all) {
      final state = e['state'] as String?;
      if (state == 'Cancelled' || state == 'Occurred' || !_forKids(e)) continue;
      final dt = e['date_time'] as Map?;
      final start = DateTime.tryParse(dt?['start'] as String? ?? '');
      final end = DateTime.tryParse(dt?['end'] as String? ?? '') ?? start;
      if (start == null || end!.isBefore(now) || start.isAfter(until)) continue;
      final addr = (e['address'] as Map?) ?? (e['organizer'] as Map?) ?? {};
      // Drop floor details ("Jemtelandsgade 3, st.") that confuse geocoding.
      final street = (addr['street'] as String?)?.split(',').first.trim();
      final zip = addr['zip_code']?.toString();
      if (street == null || zip == null) continue;
      final prices = [
        for (final t in (e['ticket_categories'] as List? ?? []))
          ((t as Map)['price'] as Map?)?['value'] as num?,
      ].whereType<num>().toList();
      final ages = _ages(e);
      final img =
          ((e['teaserImage'] as Map?)?['url'] ?? (e['image'] as Map?)?['url'])
              as String?;
      picked.add({
        'id': 'lib:${e['uuid']}',
        'title': _clean(e['title'] as String? ?? ''),
        'description': _clean(e['description'] as String? ?? ''),
        'url': e['url'],
        'image': ?img,
        // Danish wall-clock times with their offset, as the library gives them.
        'start': dt!['start'],
        'end': dt['end'] ?? dt['start'],
        'all_day': e['all_day'] == true,
        'venue': _clean(
          ((e['organizer'] as Map?)?['name'] ??
                  (e['branches'] as List?)?.firstOrNull ??
                  '')
              as String,
        ),
        'address': '$street, $zip ${addr['city'] ?? ''}'.trim(),
        'city': city,
        if (ages != null) 'min_age': ages.$1,
        if (ages != null) 'max_age': ages.$2,
        if (prices.isNotEmpty) 'price': prices.reduce((a, b) => a < b ? a : b),
        if (state == 'SoldOut') 'sold_out': true,
        'source': host,
        '_geo': '$street, $zip, Denmark',
      });
    }
    picked.sort(
      (a, b) => (a['start'] as String).compareTo(b['start'] as String),
    );
    out.addAll(picked.take(_perCity));
    stdout.writeln('$city: ${all.length} events, ${picked.length} for kids');
  }

  // Map positions for each distinct venue address.
  for (final e in out) {
    final key = e.remove('_geo') as String;
    if (!geo.containsKey(key)) {
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final parts = key.split(', ');
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'street': parts[0],
        'postalcode': parts[1],
        'country': 'Denmark',
        'format': 'jsonv2',
        'limit': '1',
      });
      try {
        var hits = jsonDecode(await _get(uri)) as List;
        if (hits.isEmpty) {
          // Free-text search copes better with abbreviations ("J Chr ...").
          await Future<void>.delayed(const Duration(milliseconds: 1100));
          hits = jsonDecode(
            await _get(
              Uri.https('nominatim.openstreetmap.org', '/search', {
                'q': '${parts[0]}, ${parts[1]}, Denmark',
                'format': 'jsonv2',
                'limit': '1',
              }),
            ),
          ) as List;
        }
        geo[key] = hits.isEmpty
            ? null
            : [double.parse(hits[0]['lat']), double.parse(hits[0]['lon'])];
      } catch (err) {
        stderr.writeln('geocode failed for $key: $err');
        continue; // not cached, so the next run retries it
      }
    }
    final ll = geo[key] as List?;
    if (ll != null) {
      e['lat'] = ll[0];
      e['lon'] = ll[1];
    }
  }
  _geoCache
    ..createSync(recursive: true)
    ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(geo));

  final located = out.where((e) => e['lat'] != null).toList();
  final file = File('$_outDir/dk_events.json')
    ..createSync(recursive: true);
  file.writeAsStringSync(
    const JsonEncoder.withIndent(' ').convert({
      'source': 'Danish public libraries (DPL CMS event API)',
      'imported': now.toUtc().toIso8601String(),
      'events': located,
    }),
  );
  stdout.writeln(
    'Wrote ${located.length} events '
    '(${out.length - located.length} without a map position dropped)',
  );
  if (failed.isNotEmpty) stdout.writeln('Failed cities: ${failed.join(', ')}');
}
