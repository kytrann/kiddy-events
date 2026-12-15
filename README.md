# Children's events feed

A small daily job that collects upcoming events for children and families
in Danish cities, and publishes them as JSON with GitHub Pages.

- `tool/import_library_events.dart`: the public libraries' calendars
  (the shared library CMS, `/api/v1/events`).
- `tool/import_venue_events.dart`: venues with a public calendar API
  (today: SMK, Statens Museum for Kunst).
- `.github/workflows/daily-import.yml`: runs both every night at 03:15 UTC
  and commits the result to `docs/`.

Only the facts are kept (title, the organiser's short tagline, time, place)
with a link back to the organiser's page, where sign-up and tickets are.
Sources are used only where robots.txt and the site's terms allow it.
Addresses are geocoded with OpenStreetMap Nominatim, at most one request a
second, and cached in `tool/.cache/geocode.json`.

Run locally: `EVENTS_OUT=docs dart run tool/import_library_events.dart`
