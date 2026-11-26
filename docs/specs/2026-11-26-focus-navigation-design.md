# Casiopea — nawigacja fokusem na stronach ze streamingiem

- **Data:** 2026-11-26
- **Status:** koncepcja uzgodniona w rozmowie (runda pytań Q1–Q21); do realizacji etapami (§9)

## 1. Cel

Casiopea służy głównie do oglądania na Apple TV stron agregujących streaming z internetu
(„jak HBO, ale home made”). Każda taka strona wygląda inaczej: inne menu, kafelki, przyciski
i odtwarzacz. Dziś po stronie porusza się kursor, co jest niewygodne.

**Cel:** po takiej stronie porusza się pilotem jak po natywnej aplikacji tvOS (podświetlenie
przeskakujące między elementami), a wideo zawsze gra w natywnym odtwarzaczu.

**Strony na start:** <https://lightflix.app/en>, <https://cinecat.eu>.

### Co wiemy o stronach startowych

- **Lightflix:** Next.js renderowany w przeglądarce; treść dociągana po załadowaniu. Górne menu
  (Home, Movies, Shows, Discover, Search, Account), karuzela hero z „Play”/„Details”, poziome
  rzędy z „View All”, kafelki to `<a href>` (plakat, ocena, rok). Trochę ARIA (`role="region"`,
  `tabindex`). Odtwarzacz otwiera `?play=true`, ładowany dynamicznie (prawdopodobnie iframe
  z obcego hosta).
- **Cinecat:** Svelte, cała treść renderowana w JS; ładuje `devtools-guard.js` (wykrywanie
  narzędzi deweloperskich — utrudnia analizę w przeglądarce na Macu).
- **Wniosek:** obie to SPA — silnik musi reagować na zmiany DOM i nawigację bez przeładowania.

## 2. Zasady

1. **Ogólny silnik najpierw, config tylko jako poprawki.** Strona bez configu ma działać
   przyzwoicie; config naprawia to, co silnik robi źle.
2. **AI pracuje offline, przy biurku.** Na Apple TV nie ma żadnych wywołań AI — TV wykonuje
   gotowy config.
3. **Wideo natywnie, gdy się da.** Fokus wchodzi też do odtwarzacza strony (iframe), żeby
   obsłużyć jego przyciski — serwery, odcinki, napisy (zmiana z 2026-11-26, §6).
4. **Projekt dla domowników** (open source, ale bez infrastruktury dla obcych użytkowników).

## 3. Nawigacja fokusem

- **Tryb domyślny na każdej stronie** (także zwykłych, np. Wikipedia). W menu kontekstowym:
  „Na tej stronie używaj kursora” — zapamiętywane per domena.
- **Wykrywanie elementów:** linki, przyciski, `[role=button]`, `tabindex>=0`, elementy
  z handlerem kliknięcia / `cursor:pointer`, kafelki z obrazkami; widoczne i niezasłonięte.
  `MutationObserver` + zmiany URL (History API) odświeżają listę.
- **Wybór sąsiada:** geometryczny, w kierunku strzałki/swipe'a.
- **Rzędy:** kontener z elementami w jednej linii to rząd (heurystyka lub `rows` z configu).
  Po powrocie do rzędu fokus wraca na ostatnio podświetlony kafelek.
- **Przewijanie:** podświetlony rząd trzymany w środkowej części ekranu; w poziomym rzędzie
  przewija się sam rząd.
- **Wygląd:** wstrzykiwany CSS — skala ok. 1.08×, cień, jasna obwódka, płynna animacja. Gdy
  powiększenie byłoby ucięte (`overflow: hidden`), tylko obwódka.
- **Pola tekstowe:** Select otwiera klawiaturę tvOS; pole jest też publikowane do Casiopea
  Remote (jak dziś).
- **Kursor jako awaryjny:** z menu kontekstowego („Tryb kursora”, wyjście przez Menu) albo
  automatycznie, gdy silnik nie znajdzie na stronie klikalnych elementów.

## 4. Pilot

| Przycisk | Akcja |
|---|---|
| Swipe / strzałki | ruch fokusu |
| Select | klik w podświetlony element |
| Menu / Back | zamknij nakładkę/popup na stronie → wstecz w historii → na stronie głównej serwisu: Ulubione |
| Play/Pause | odtwarzanie/pauza wideo na stronie, bez względu na fokus |
| Długie Select | menu kontekstowe: nowa karta, dodaj do ulubionych, tryb kursora, kursor na tej domenie |
| Przytrzymanie Menu | pasek przeglądarki (adres, karty) |

Obecne skróty pod podwójnym naciśnięciem strzałek znikają (kolidowałyby z szybkim ruchem fokusu).

## 5. Reklamy i popupy

Blokowanie jest częścią projektu, nie dodatkiem — inaczej fokus „ucieka” na reklamy.

- Blokada otwierania nowych okien/kart bez wyraźnej akcji użytkownika.
- Lista blokowanych domen reklamowych (content blocker WebKit).
- Pełnoekranowe nakładki traktowane jako „do zamknięcia” — zamyka je Menu (heurystyka lub
  `dismiss` z configu).

## 6. Wideo

- Gdy w dowolnej ramce pojawi się `<video>`, Casiopea przejmuje je do natywnego odtwarzacza
  (już istnieje: przewijanie, napisy, wznawianie). Skrypty Casiopei działają we wszystkich
  ramkach (`forMainFrameOnly: NO`).
- **`blob:` / MSE (hls.js):** skrypt w każdej ramce podsłuchuje `fetch`/XHR i zapamiętuje
  ostatni adres `.m3u8`/`.mp4` z nagłówkami (Referer, Origin); natywny odtwarzacz dostaje ten
  adres. Gdy to zawiedzie (np. tokeny powiązane z przeglądarką) — odtwarzacz strony na pełnym
  ekranie, sterowany pilotem (Play/Pause, przewijanie strzałkami).
- **Fokus wchodzi do iframe'a odtwarzacza** (zmiana względem pierwotnego „iframe = jeden
  kafelek”). Silnik działa w każdej ramce; główna ramka przekazuje polecenia do ramki, w którą
  wszedł fokus, przez `postMessage`:
  - Select na iframe'ie wchodzi do środka; w środku Select klika podświetlony element
    (zdarzenia pointer/mouse + `click`).
  - Strzałka bez celu w środku wychodzi z ramki i idzie dalej po stronie.
  - Menu zamyka nakładkę w ramce, a gdy jej nie ma — wychodzi z ramki.
  - Ramka bez elementów do podświetlenia (np. sam canvas): Select klika jej środek.
  - Ramka, której silnik nie odpowie (zablokowane skrypty): wraca do roli zwykłego kafelka.
  - Play/Pause bez wideo w głównej ramce trafia do ramek wielkości odtwarzacza.
- Heurystyka prawdziwego przycisku play (`play` z configu, potem największy element z ikoną
  play) i obrona przed fałszywymi przyciskami zostają na etap 3.

## 7. Config per strona

Deklaratywny JSON, **bez własnego JavaScriptu** (generuje go AI — ma być bezpieczny i łatwy do
przejrzenia). Gdy czegoś nie da się opisać JSON-em, rozszerzamy silnik, nie config.

```json
{
  "domains": ["lightflix.app"],
  "ignore": ["footer", ".ad-banner"],
  "rows": ["section[role=region]"],
  "menu": "header nav",
  "initialFocus": { "/en": ".hero a[href*='play=true']" },
  "play": [".player-overlay .play"],
  "dismiss": [".modal-backdrop"]
}
```

- **Dopasowanie po domenie** z listą aliasów (mirrory). Aliasy dopisywane ręcznie w panelu
  Remote; bez automatycznego rozpoznawania nowych adresów.
- **Dystrybucja bez osobnego serwera:** configi w repo, wbudowane w aplikację. Nowszy config
  można wysłać z Maca przez API Casiopea Remote (`POST /api/site-config`); TV zapisuje go
  lokalnie i ma on pierwszeństwo przed wbudowanym. Panel Remote pokazuje listę configów
  (wyłącz/usuń).

## 8. Tworzenie configu przez AI i testy

- **Snapshot z TV:** `GET /api/site-snapshot` zwraca zrzut ekranu, uproszczony DOM, elementy
  wykryte przez silnik (z pozycjami), aktywny config i miejsca, gdzie fokus utknął. AI widzi
  stronę dokładnie tak jak TV (ten sam silnik, user agent, bez problemu z `devtools-guard.js`).
- **Pętla:** sterujesz pilotem i mówisz, gdzie fokus działa źle → Claude Code na Macu pobiera
  snapshot, pisze/poprawia config → wysyła go na TV (§7) → sprawdzasz.
- **Testy:** silnik fokusu to osobny moduł JS. Snapshoty trafiają do repo jako przypadki testowe
  („z kafelka X strzałka w prawo → kafelek Y”), uruchamiane w Node na Macu, bez Apple TV —
  jak obecne testy Remote. Każda poprawka silnika jest sprawdzana na wszystkich stronach.

## 9. Etapy

1. **Silnik fokusu i nowy pilot** (§3, §4) — na Lightflix, bez configu.
2. **Blokowanie popupów i reklam** (§5).
3. **Wideo:** przechwytywanie strumienia, nakładki play, fallback pełnoekranowy (§6).
4. **Configi, snapshot, wysyłanie z Maca i testy na snapshotach** (§7, §8).

Każdy etap kończy się używalnym stanem aplikacji.
