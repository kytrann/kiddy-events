// Imports children's and family events straight from venues that publish
// their calendar as public, machine-readable data, into
// assets/events/dk_venue_events.json, which the app bundles next to the
// library events.
//
// Only the facts are kept: title, the venue's own one-line tagline, dates,
// place and a link back to the venue's page, where sign-up and tickets are.
// Each event's dates become one entry per date, like the library events.
//
// Sources (each checked for a public API and robots.txt allowing it):
//  - SMK, Statens Museum for Kunst: the WordPress REST API of smk.dk,
//    events tagged "For børn", "Børnenes Værksted", "Børneomvisning" and
//    "søndag for børn".
//
// Aggregator sites such as bornibyen.dk are deliberately not used: their
// terms forbid commercial reuse and reserve text and data mining.
//
// Run:  dart run tool/import_venue_events.dart

import 'dart:convert';
import 'dart:io';

const _ua = 'kids-places-prototype/0.1 (event import script)';

/// Output folder: the app's bundled copy by default; the daily job sets
/// EVENTS_OUT=docs to publish the files with GitHub Pages.
final _outDir = Platform.environment['EVENTS_OUT'] ?? 'assets/events';
const _days = 120;

/// Where SMK's events take place. Most are in the main building; events
/// in the Royal Cast Collection say so in the title.
const _smk = (
  venue: 'SMK – Statens Museum for Kunst',
  address: 'Sølvgade 48-50, 1307 København K',
  lat: 55.68877,
  lon: 12.57842,
);
const _casts = (
  venue: 'Den Kongelige Afstøbningssamling',
  address: 'Toldbodgade 40, 1253 København K',
  lat: 55.68658,
  lon: 12.59454,
);

/// SMK tag ids for children's events.
const _smkKidTags = [27, 29, 31, 1328];

Future<String> _get(Uri uri) async {
  for (var attempt = 1; ; attempt++) {
    final client = HttpClient()
      ..userAgent = _ua
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) return body;
      throw HttpException('HTTP ${res.statusCode} for $uri');
    } catch (e) {
      if (attempt == 3) rethrow;
      await Future<void>.delayed(Duration(seconds: 3 * attempt));
    } finally {
      client.close();
    }
  }
}

String _clean(String s) => s
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&#8211;', '–')
    .replaceAll('&#8217;', '’')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// "2027-01-03" and "10:00" → "2027-01-03T10:00:00+01:00", Danish time.
String _iso(String day, String time) {
  final d = DateTime.parse(day);
  // Summer time: last Sunday of March to last Sunday of October (close enough
  // for a calendar; the app only uses the wall-clock part).
  final summer =
      d.month > 3 && d.month < 10 ||
      (d.month == 3 && d.day >= 25) ||
      (d.month == 10 && d.day < 25);
  return '${day}T$time:00${summer ? '+02:00' : '+01:00'}';
}

Future<List<Map<String, dynamic>>> _smkEvents(DateTime now) async {
  final list = jsonDecode(
    await _get(
      Uri.https('www.smk.dk', '/wp-json/wp/v2/event', {
        'tags': _smkKidTags.join(','),
        'per_page': '40',
        '_fields': 'id',
      }),
    ),
  ) as List;
  final today = now.toIso8601String().substring(0, 10);
  final until = now
      .add(const Duration(days: _days))
      .toIso8601String()
      .substring(0, 10);
  final out = <Map<String, dynamic>>[];
  for (final item in list) {
    final id = (item as Map)['id'];
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final e = jsonDecode(
      await _get(Uri.https('www.smk.dk', '/wp-json/wp/v2/event/$id')),
    ) as Map<String, dynamic>;
    if (e['show_in_calendar'] != true || e['info_screen_only'] == true) {
      continue;
    }
    final rec = e['recurrences'];
    if (rec is! Map || rec.isEmpty) continue;
    final days =
        rec.keys
            .cast<String>()
            .where((d) => d.compareTo(today) >= 0 && d.compareTo(until) <= 0)
            .toList()
          ..sort();
    if (days.isEmpty) continue;
    final comp = ((e['components'] as List?)?.firstOrNull as Map?) ?? {};
    final title = _clean(
      (e['title'] is Map ? e['title']['rendered'] : e['title']) as String,
    );
    final place = title.contains('Afstøbningssamling') ? _casts : _smk;
    for (final day in days) {
      for (final (i, slot) in (rec[day] as List).indexed) {
        final s = slot as Map;
        final start = s['start_time'] as String? ?? '10:00';
        final end = s['end_time'] as String? ?? start;
        out.add({
          'id': 'smk:$id:$day${i == 0 ? '' : ':$i'}',
          'title': title,
          'description': _clean(comp['header_light'] as String? ?? ''),
          'url': e['link'],
          if (comp['image_url'] is String) 'image': comp['image_url'],
          'start': _iso(day, start),
          'end': _iso(day, end),
          'all_day': false,
          'venue': place.venue,
          'address': place.address,
          'city': 'copenhagen',
          // No price: the collection is free, and the workshops are free
          // with admission.
          'source': 'smk.dk',
          'lat': place.lat,
          'lon': place.lon,
        });
      }
    }
    stdout.writeln('SMK: $title – ${days.length} dates');
  }
  return out;
}

Future<void> main() async {
  final now = DateTime.now();
  final events = <Map<String, dynamic>>[];
  try {
    events.addAll(await _smkEvents(now));
  } catch (e) {
    stderr.writeln('SMK failed: $e');
  }
  events.sort((a, b) => (a['start'] as String).compareTo(b['start'] as String));
  File('$_outDir/dk_venue_events.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'source': 'Venue calendars (SMK)',
        'imported': now.toUtc().toIso8601String(),
        'events': events,
      }),
    );
  stdout.writeln('Wrote ${events.length} venue events');
}
