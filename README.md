# Children's events feed

A small daily job that collects upcoming events for children and families
in Danish cities, and publishes them as JSON with GitHub Pages.

- `tool/import_library_events.dart`: the public libraries' calendars
  (the shared library CMS, `/api/v1/events`).
- `tool/import_venue_events.dart`: venues' own calendars: SMK, Det Kgl.
  Bibliotek, Nationalmuseet, Statens Naturhistoriske Museum and Den Gamle By.
  From pages that aren't an API, only facts are kept (title, dates, place,
  link), not texts or pictures.
- `.github/workflows/daily-import.yml`: runs both every night at 03:15 UTC
  and commits the result to `docs/`.

Only the facts are kept (title, the organiser's short tagline, time, place)
with a link back to the organiser's page, where sign-up and tickets are.
Sources are used only where robots.txt and the site's terms allow it.
Addresses are geocoded with OpenStreetMap Nominatim, at most one request a
second, and cached in `tool/.cache/geocode.json`.

Run locally: `EVENTS_OUT=docs dart run tool/import_library_events.dart`

## Photos

Events from venues whose own pictures we don't copy get a freely licensed
photo of the venue from Wikimedia Commons instead (`tool/venue_photos.json`,
copies in `docs/img/`). The app shows each photo's author and licence with
it, as the licences require:

- Den Sorte Diamant: Julian Herzog, CC BY 4.0
- Bibliotekshaven: Tanya Dedyukhina, CC BY 3.0
- Nationalmuseet, Danmarks Oldtid: John Lee/Arnold Mikkelsen, Nationalmuseet, CC BY-SA 3.0
- Geologisk Museum (Statens Naturhistoriske Museum): Orf3us, CC BY 4.0
- Den Gamle By: Simon Burchell, CC BY-SA 4.0
- Den Gamle By at Christmas: Kenny Arne Lang Antonsen, CC BY-SA 4.0

The copies are scaled down; otherwise unchanged. Links to each file's
Commons page are in `tool/venue_photos.json`.
