// Imports children's and family events straight from venues that publish
// their calendar as public, machine-readable data, into
// assets/events/dk_venue_events.json, which the app bundles next to the
// library events.
//
// Only the facts are kept: title, the venue's own one-line tagline, dates,
// place and a link back to the venue's page, where sign-up and tickets are.
// Each event's dates become one entry per date, like the library events.
//
// Sources (each checked for robots.txt allowing it and for terms that don't
// reserve text and data mining):
//  - SMK, Statens Museum for Kunst: the WordPress REST API of smk.dk,
//    events tagged "For børn", "Børnenes Værksted", "Børneomvisning" and
//    "søndag for børn".
//  - Det Kgl. Bibliotek: the series page "Børn og deres voksne", and each
//    event's schema.org data for its times.
//  - Nationalmuseet: the calendar page's embedded data, events tagged
//    "Familieaktivitet" or "Familierundvisning".
//  - Statens Naturhistoriske Museum: the events list, type "For familier".
//  - Den Gamle By: the programme page ("Oplevelser for hele familien").
//
// From pages that aren't an API, only facts are kept (title, dates, place,
// link), not the venue's texts or pictures.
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
      ..connectionTimeout = const Duration(seconds: 40);
    try {
      // A server that stops answering mustn't hang the daily job.
      const limit = Duration(seconds: 90);
      final req = await client.getUrl(uri).timeout(limit);
      final res = await req.close().timeout(limit);
      final body = await res.transform(utf8.decoder).join().timeout(limit);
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

typedef _Place = ({String venue, String address, double lat, double lon});

const _kbCph = (
  venue: 'Det Kgl. Bibliotek, Den Sorte Diamant',
  address: 'Søren Kierkegaards Plads 1, 1221 København K',
  lat: 55.67318,
  lon: 12.58244,
);
const _kbAarhus = (
  venue: 'Det Kgl. Bibliotek, Aarhus',
  address: 'Victor Albecks Vej 1, 8000 Aarhus C',
  lat: 56.16672,
  lon: 10.20328,
);
const _natmus = (
  venue: 'Nationalmuseet',
  address: 'Ny Vestergade 10, 1471 København K',
  lat: 55.67467,
  lon: 12.57476,
);
const _snm = (
  venue: 'Statens Naturhistoriske Museum',
  address: 'Sølvgade 83, 1307 København K',
  lat: 55.68708,
  lon: 12.57705,
);
const _dgb = (
  venue: 'Den Gamle By',
  address: 'Viborgvej 2, 8000 Aarhus C',
  lat: 56.15886,
  lon: 10.19217,
);

const _months = {
  'januar': 1,
  'februar': 2,
  'marts': 3,
  'april': 4,
  'maj': 5,
  'juni': 6,
  'juli': 7,
  'august': 8,
  'september': 9,
  'oktober': 10,
  'november': 11,
  'december': 12,
};
const _weekdays = {
  'mandag': 1,
  'tirsdag': 2,
  'onsdag': 3,
  'torsdag': 4,
  'fredag': 5,
  'lørdag': 6,
  'søndag': 7,
};

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

String _unescape(String s) => _clean(
  s
      .replaceAll('&#039;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>'),
);

/// One event entry in the app's format; [start] and [end] are local
/// "2027-01-24" days with "10:00" times, or no times for all-day events.
Map<String, dynamic> _entry({
  required String id,
  required String title,
  required String url,
  required String day,
  String? endDay,
  String? from,
  String? to,
  required _Place place,
  required String city,
  required String source,
}) => {
  'id': id,
  'title': title,
  'description': '',
  'url': url,
  'start': _iso(day, from ?? '00:00'),
  'end': _iso(endDay ?? day, to ?? from ?? '23:59'),
  'all_day': from == null,
  'venue': place.venue,
  'address': place.address,
  'city': city,
  'source': source,
  'lat': place.lat,
  'lon': place.lon,
};

/// Det Kgl. Bibliotek: the events on the children's series page, with times
/// from each event page's schema.org data.
Future<List<Map<String, dynamic>>> _kbEvents(DateTime now) async {
  final page = await _get(
    Uri.https('www.kb.dk', '/arrangementer/serier/boern-og-deres-voksne'),
  );
  final urls = {
    for (final m in RegExp(
      r'rdl-card-event[\s\S]*?href="(https://www\.kb\.dk/arrangementer/[^"]+)"',
    ).allMatches(page))
      m.group(1)!,
  };
  final out = <Map<String, dynamic>>[];
  final until = now.add(const Duration(days: _days));
  for (final url in urls) {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final html = await _get(Uri.parse(url));
    Map? event;
    for (final m in RegExp(
      r'<script[^>]+application/ld\+json[^>]*>([\s\S]*?)</script>',
    ).allMatches(html)) {
      final d = jsonDecode(m.group(1)!);
      final graph = d is Map ? (d['@graph'] as List? ?? [d]) : d as List;
      event ??= graph
          .whereType<Map>()
          .where((g) => g['@type'] == 'Event')
          .firstOrNull;
    }
    if (event == null) continue;
    // The Danish wall-clock time as written ("2027-01-24T10:00:00+0100"),
    // whatever time zone the import runs in.
    DateTime? wall(Object? s) => s is String && s.length >= 16
        ? DateTime.tryParse(s.substring(0, 16))
        : null;
    final localStart = wall(event['startDate']);
    if (localStart == null) continue;
    final localEnd = wall(event['endDate']) ?? localStart;
    if (localEnd.isBefore(now) || localStart.isAfter(until)) continue;
    final sameDay = _day(localStart) == _day(localEnd);
    final where = jsonEncode(event['location'] ?? '');
    final place = where.contains('Aarhus') ? _kbAarhus : _kbCph;
    String hm(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    out.add(
      _entry(
        id: 'kb:${url.split('/').last}',
        title: _unescape(event['name'] as String),
        url: url,
        day: _day(localStart),
        endDay: _day(localEnd),
        // An activity that runs for days (a treasure hunt in an exhibition)
        // is open all day, not from one time to another.
        from: sameDay ? hm(localStart) : null,
        to: sameDay ? hm(localEnd) : null,
        place: place,
        city: place == _kbAarhus ? 'aarhus' : 'copenhagen',
        source: 'kb.dk',
      ),
    );
  }
  stdout.writeln('KB: ${out.length} events');
  return out;
}

/// Nuxt's page payload: a flat JSON array where objects point to other
/// entries by index. Resolves it into plain maps and lists.
Object? _nuxt(String html) {
  final m = RegExp(r'<script[^>]*id="__NUXT_DATA__"[^>]*>([\s\S]*?)</script>')
      .firstMatch(html);
  if (m == null) return null;
  final arr = jsonDecode(m.group(1)!) as List;
  final memo = <int, Object?>{};
  const wrappers = {
    'Reactive',
    'ShallowReactive',
    'Ref',
    'ShallowRef',
    'EmptyRef',
    'EmptyShallowRef',
  };
  Object? r(int i) {
    if (memo.containsKey(i)) return memo[i];
    final v = arr[i];
    if (v is List) {
      if (v.isNotEmpty && v.first is String && wrappers.contains(v.first)) {
        return memo[i] = v.length > 1 && (v[1] as int) >= 0
            ? r(v[1] as int)
            : null;
      }
      if (v.isNotEmpty && v.first == 'Date') return memo[i] = v[1];
      if (v.isNotEmpty && v.first is String) return memo[i] = null;
      final out = <Object?>[];
      memo[i] = out;
      out.addAll(v.map((x) => x is int ? (x < 0 ? null : r(x)) : x));
      return out;
    }
    if (v is Map) {
      final out = <String, Object?>{};
      memo[i] = out;
      v.forEach(
        (k, x) => out[k as String] = x is int ? (x < 0 ? null : r(x)) : x,
      );
      return out;
    }
    return memo[i] = v;
  }

  return r(0);
}

/// Nationalmuseet: family activities and family tours from the calendar.
Future<List<Map<String, dynamic>>> _natmusEvents(DateTime now) async {
  final data =
      _nuxt(await _get(Uri.https('nationalmuseet.dk', '/kalender'))) as Map?;
  final blocks =
      ((data?['data'] as Map?)?['/kalender'] as Map?)?['blocks'] as List? ?? [];
  final dates = blocks
      .whereType<Map>()
      .map((b) => (b['data'] as Map?)?['dates'])
      .whereType<List>()
      .firstOrNull;
  if (dates == null) throw const FormatException('calendar data not found');
  final out = <Map<String, dynamic>>[];
  for (final d in dates.whereType<Map>()) {
    // "12/15/2026"
    final p = (d['id'] as String).split('/');
    final day = '${p[2]}-${p[0]}-${p[1]}';
    final hours = RegExp(r'(\d\d:\d\d)\s*-\s*(\d\d:\d\d)')
        .firstMatch(jsonEncode(d['date']));
    for (final e in (d['events'] as List).whereType<Map>()) {
      final tags = (e['tags'] as List? ?? []).join(' ');
      if (!tags.contains('Familie')) continue;
      final path = (e['link'] as Map?)?['url'] as String? ?? '';
      final times = (e['timeframes'] as List? ?? []).join(' ');
      final at = RegExp(r'(\d\d)[:.](\d\d)').firstMatch(times);
      final from = at == null ? null : '${at[1]}:${at[2]}';
      out.add(
        _entry(
          id: 'natmus:${e['id']}:$day',
          title: _clean(e['title'] as String),
          url: 'https://nationalmuseet.dk$path',
          day: day,
          // "Hele dagen": during opening hours.
          from: from ?? hours?.group(1),
          to: from == null ? hours?.group(2) : null,
          place: _natmus,
          city: 'copenhagen',
          source: 'nationalmuseet.dk',
        )..['_tag'] = tags,
      );
    }
  }
  stdout.writeln('Nationalmuseet: ${out.length} event dates');
  return out;
}

/// "24.02.2027" or "20.03 - 29.03.2027".
(DateTime, DateTime)? _dottedRange(String s) {
  final m = RegExp(
    r'(\d\d)\.(\d\d)(?:\.(\d{4}))?\s*(?:-\s*(\d\d)\.(\d\d)\.(\d{4}))?',
  ).firstMatch(s);
  if (m == null) return null;
  final endYear = int.parse(m[6] ?? m[3] ?? '0');
  if (endYear == 0) return null;
  final end = m[4] == null
      ? DateTime(endYear, int.parse(m[2]!), int.parse(m[1]!))
      : DateTime(endYear, int.parse(m[5]!), int.parse(m[4]!));
  var start = DateTime(
    int.parse(m[3] ?? '$endYear'),
    int.parse(m[2]!),
    int.parse(m[1]!),
  );
  if (start.isAfter(end))
    start = DateTime(start.year - 1, start.month, start.day);
  return (start, end);
}

/// Statens Naturhistoriske Museum: events of type "For familier".
Future<List<Map<String, dynamic>>> _snmEvents(DateTime now) async {
  final html = await _get(Uri.https('snm.dk', '/da/alle-arrangementer'));
  final out = <Map<String, dynamic>>[];
  for (final a in RegExp(
    r'<article class="node node--type-event[\s\S]*?</article>',
  ).allMatches(html)) {
    final card = a.group(0)!;
    if (!card.contains('For familier')) continue;
    final href = RegExp(r'href="([^"]+)"').firstMatch(card)?[1];
    final title = RegExp(r'field--name-title[^>]*>([\s\S]*?)</span>')
        .firstMatch(card)?[1];
    final range = _dottedRange(
      RegExp(r'class="date">([\s\S]*?)</div>').firstMatch(card)?[1] ?? '',
    );
    if (href == null || title == null || range == null) continue;
    if (range.$2.isBefore(DateTime(now.year, now.month, now.day))) continue;
    out.add(
      _entry(
        id: 'snm:${href.split('/').last}',
        title: _unescape(title),
        url: 'https://snm.dk$href',
        day: _day(range.$1),
        endDay: _day(range.$2),
        place: _snm,
        city: 'copenhagen',
        source: 'snm.dk',
      ),
    );
  }
  stdout.writeln('SNM: ${out.length} family events');
  return out;
}

/// Den Gamle By: the programme. "18. november – 17. december | Onsdage &
/// torsdage" becomes one entry per Wednesday and Thursday; a plain range
/// becomes one entry that runs the whole time, like an exhibition.
Future<List<Map<String, dynamic>>> _dgbEvents(DateTime now) async {
  final html = await _get(
    Uri.https('www.dengamleby.dk', '/planlaeg-besog/program/'),
  );
  final today = DateTime(now.year, now.month, now.day);
  final until = today.add(const Duration(days: _days));
  final out = <Map<String, dynamic>>[];
  for (final a in RegExp(
    r'<a class="item" href="(/planlaeg-besog/program/[^"]+)">([\s\S]*?)</a>',
  ).allMatches(html)) {
    final title = RegExp(r'class="name[^"]*">([\s\S]*?)</div>')
        .firstMatch(a[2]!)?[1];
    final when = _unescape(
      RegExp(r'<strong[^>]*>([\s\S]*?)</strong>').firstMatch(a[2]!)?[1] ?? '',
    ).toLowerCase();
    final m = RegExp(
      r'(\d{1,2})\.\s*([a-zæøå]+)(?:\s*[–-]\s*(\d{1,2})\.\s*([a-zæøå]+))?',
    ).firstMatch(when);
    if (title == null || m == null) continue;
    // Offers meant for adults only, e.g. for people living with dementia.
    if (RegExp(
      r'demens|kun for voksne|pensionist',
      caseSensitive: false,
    ).hasMatch(a[2]!)) {
      continue;
    }
    final m1 = _months[m[2]], m2 = _months[m[4] ?? m[2]];
    if (m1 == null || m2 == null) continue;
    // No year on the page: the range is this season's, ending soon or ahead.
    var start = DateTime(now.year, m1, int.parse(m[1]!));
    var end = DateTime(now.year, m2, int.parse(m[3] ?? m[1]!));
    if (end.isBefore(start)) end = DateTime(end.year + 1, end.month, end.day);
    if (end.isBefore(today.subtract(const Duration(days: 60)))) {
      start = DateTime(start.year + 1, start.month, start.day);
      end = DateTime(end.year + 1, end.month, end.day);
    }
    if (end.isBefore(today) || start.isAfter(until)) continue;
    final days = {
      for (final e in _weekdays.entries)
        if (when.contains('${e.key}e') || when.contains('${e.key}s')) e.value,
    };
    final name = _unescape(title.replaceAll(RegExp(r'<br\s*/?>'), ' '));
    final url = 'https://www.dengamleby.dk${a[1]}';
    final slug = a[1]!.split('/').where((s) => s.isNotEmpty).last;
    if (days.isEmpty) {
      out.add(
        _entry(
          id: 'dgb:$slug',
          title: name,
          url: url,
          day: _day(start),
          endDay: _day(end),
          place: _dgb,
          city: 'aarhus',
          source: 'dengamleby.dk',
        ),
      );
      continue;
    }
    for (var d = start; !d.isAfter(end); d = d.add(const Duration(days: 1))) {
      if (d.isBefore(today) || !days.contains(d.weekday)) continue;
      out.add(
        _entry(
          id: 'dgb:$slug:${_day(d)}',
          title: name,
          url: url,
          day: _day(d),
          place: _dgb,
          city: 'aarhus',
          source: 'dengamleby.dk',
        ),
      );
    }
  }
  stdout.writeln('Den Gamle By: ${out.length} entries');
  return out;
}

/// Our own texts (tool/venue_texts.json), keyed by the event's link, for
/// the sources whose wording we don't copy. Events without one get a
/// plain line built from facts, and are listed so a text can be written.
void _addTexts(List<Map<String, dynamic>> events) {
  final file = File('tool/venue_texts.json');
  final texts = file.existsSync()
      ? jsonDecode(file.readAsStringSync()) as Map<String, dynamic>
      : <String, dynamic>{};
  final missing = <String>{};
  for (final e in events) {
    final tag = e.remove('_tag') as String? ?? '';
    if (e['source'] == 'smk.dk') continue;
    final own = texts[e['url']];
    if (own is Map) {
      e.addAll({...own}..removeWhere((k, _) => k.startsWith('_')));
      continue;
    }
    final title = e['title'] as String;
    final kbKids = RegExp(r'^Børnenes Bibliotek:\s*(.+)$').firstMatch(title);
    if (kbKids != null) {
      final what = kbKids[1]!;
      e
        ..['description'] =
            'Kreativt værksted i Børnenes Bibliotek på 2. sal i Den Sorte '
            'Diamant: ${what[0].toLowerCase()}${what.substring(1)}. Der er '
            'også børnebøger, spil og udklædning. Søndag kl. 10-16, gratis, '
            'for børn på 4-11 år og deres voksne.'
        ..['min_age'] = 4
        ..['max_age'] = 11
        ..['price'] = 0;
    } else if (tag.contains('Familierundvisning')) {
      e['description'] =
          'Rundvisning for familier på Nationalmuseet. Se pris og book '
          'plads på museets side.';
    } else if (tag.contains('Familieaktivitet')) {
      e
        ..['description'] =
            'Aktivitet for familier på Nationalmuseet. Børn under 18 år går '
            'gratis ind.'
        ..['kids_free'] = true;
    } else {
      missing.add('${e['title']}  ${e['url']}');
    }
  }
  if (missing.isNotEmpty) {
    stdout.writeln('No own text yet (add to tool/venue_texts.json):');
    for (final m in missing) {
      stdout.writeln('  $m');
    }
  }
}

/// A free photo (tool/venue_photos.json) for events whose venue's own
/// pictures we don't copy, with the credit its licence asks for.
void _addPhotos(List<Map<String, dynamic>> events) {
  final file = File('tool/venue_photos.json');
  if (!file.existsSync()) return;
  final cfg = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final photos = cfg['photos'] as Map<String, dynamic>;
  final rules = (cfg['rules'] as List).cast<Map<String, dynamic>>();
  for (final e in events) {
    if (e['image'] != null) continue;
    for (final r in rules) {
      if (r['source'] != e['source']) continue;
      if (r['city'] != null && r['city'] != e['city']) continue;
      if (r['url'] != null && !(e['url'] as String).contains(r['url'])) {
        continue;
      }
      final t = r['title'] as String?;
      if (t != null &&
          !RegExp(
            t.replaceFirst('(?i)', ''),
            caseSensitive: !t.startsWith('(?i)'),
          ).hasMatch(e['title'] as String)) {
        continue;
      }
      e['photo'] = photos[r['photo']];
      break;
    }
  }
}

Future<void> main() async {
  final now = DateTime.now();
  final events = <Map<String, dynamic>>[];
  final failed = <String>[];
  final file = File('$_outDir/dk_venue_events.json');
  // Yesterday's events, to fall back on for a source that is down today.
  final last = file.existsSync()
      ? jsonDecode(file.readAsStringSync()) as Map
      : const {};
  final previous = (last['events'] as List? ?? []).cast<Map<String, dynamic>>();
  // The day each source last worked.
  final lastOk = {...(last['last_ok'] as Map? ?? {})}.cast<String, String>();
  for (final (name, source, load) in [
    ('SMK', 'smk.dk', _smkEvents),
    ('KB', 'kb.dk', _kbEvents),
    ('Nationalmuseet', 'nationalmuseet.dk', _natmusEvents),
    ('SNM', 'snm.dk', _snmEvents),
    ('Den Gamle By', 'dengamleby.dk', _dgbEvents),
  ]) {
    try {
      events.addAll(await load(now));
      lastOk[source] = _day(now);
    } catch (e) {
      stderr.writeln('$name failed: $e');
      // A site having a bad day is only a warning; down for three days
      // running, it needs a look.
      final since = DateTime.tryParse(lastOk[source] ?? '');
      if (since == null || now.difference(since).inDays >= 3) {
        failed.add(name);
      } else {
        stdout.writeln('::warning::$name did not answer today');
      }
      final today = _day(now);
      final kept = [
        for (final e in previous)
          if (e['source'] == source &&
              (e['end'] as String).substring(0, 10).compareTo(today) >= 0)
            e,
      ];
      events.addAll(kept);
      stderr.writeln('  kept ${kept.length} of its events from last time');
    }
  }
  _addTexts(events);
  _addPhotos(events);
  events.sort((a, b) => (a['start'] as String).compareTo(b['start'] as String));
  file
    ..createSync(recursive: true)
    ..writeAsStringSync(
      const JsonEncoder.withIndent(' ').convert({
        'source':
            'Venue calendars (SMK, Det Kgl. Bibliotek, Nationalmuseet, '
            'Statens Naturhistoriske Museum, Den Gamle By)',
        'imported': now.toUtc().toIso8601String(),
        'last_ok': lastOk,
        'events': events,
      }),
    );
  stdout.writeln('Wrote ${events.length} venue events');
  // A broken source shows as a failed job run, so it gets noticed and fixed.
  if (failed.isNotEmpty) {
    stderr.writeln('Not working for 3 days or more: ${failed.join(', ')}');
    exitCode = 1;
  }
}
