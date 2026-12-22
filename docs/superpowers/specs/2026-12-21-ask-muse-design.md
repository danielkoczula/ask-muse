# ask-muse: projekt

Status: zaakceptowany 2026-12-22. Data: 2026-12-21.

> Notatka historyczna: opisuje pierwszą wersję, sterującą oknem (dziś `--engine app`). Tryb sieciowy z tokenem i parowaniem doszedł później. Stan bieżący opisuje README.

## Po co
Darmową aplikację Muse (Meta) na Macu chcemy wywoływać z terminala i z agentów (Claude Code, harness) tak jak `codex` i `agy`. Oficjalny Muse Code CLI jest płatny, więc odpada.

## Cele (v1)
- nowy czat przy każdym wywołaniu, kontynuacja po ID, lista i odczyt czatów
- prompt z argumentu, stdin lub pliku; pliki tekstowe, obrazy, PDF
- wyjście `text`, `json`, `stream-json`; odpowiedź zgodna ze schematem JSON
- timeout, zatrzymanie, kody wyjścia, `doctor`, `usage`
- role: doradca, reviewer oraz wykonawca zwracający diff
- skill `delegate-to-muse`

## Poza zakresem
Głos, generowanie obrazów, konektory i zadania cykliczne (v2), wybór modelu (nie widać przełącznika), równoległe wywołania, usuwanie czatów.

## Czego narzędzie nigdy nie robi
- nie używa tokenów, prywatnego API ani dekompilacji aplikacji
- nie zatwierdza zgód, o które prosi Muse
- nie pisze w głównym czacie, nie rusza szkiców, niczego nie kasuje, nie zmienia ustawień
- nie obchodzi limitów
- nie zgaduje: gdy element okna nie jest jednoznacznie rozpoznany, przerywa bez wpisywania i klikania

## Rozważone podejścia
1. **Aplikacja Mac przez Dostępność (wybrane).** Obecne logowanie, sprawdzone próbą. Wada: jedno okno i zależność od wyglądu aplikacji.
2. muse.ai w osobnym profilu Chrome. Łatwiejsze pliki i równoległość, ale drugie logowanie; niesprawdzone. Plan B.
3. Muse Code CLI lub API Meta. Najstabilniejsze, płatne. Odrzucone.

## Fakty z próby (Muse 18.2, interfejs polski)
- `AXWindow` id `hatch-full` zawiera `AXWebArea`; jego `AXURL` ma ścieżkę `/` (główny), `/thread/new` lub `/thread/<uuid>`.
- „Nowy czat poboczny”, wpisanie `AXValue` w `AXTextArea` i „Wyślij” przez `AXPress` działają przy innej aplikacji na wierzchu. Pole pojawia się z opóźnieniem, trzeba na nie czekać.
- Przycisk „Zatrzymaj” istnieje, gdy Muse pracuje. Odpowiedź w jedynym pomiarze pojawiła się od razu w całości.
- Wiadomości są w `AXGroup` o podroli `AXApplicationLog`. Tekst trzeba czytać przez `AXTextMarkerRangeForUIElement` + `AXStringForTextMarkerRange`; samo `AXStaticText` gubi wcięcia. Bloki kodu mają podrolę `AXCodeStyleGroup`. Diff odczytany tak przeszedł `git apply`.
- „Skopiuj odpowiedź” w obu próbach skopiował pytanie użytkownika. Schowka nie używamy.
- Wiersze czatów to `AXButton` z pierwszą klasą DOM `group/nav-row`; `AXPress` ich nie otwiera, działa fokus + Enter wysłany do procesu Muse. Wiersz nie ujawnia ID, a tytuł bywa zmieniany przez Muse.
- Link „Czat” wraca do głównego czatu.
- Wpisanie 10 000 znaków (1000 linii) trwało 7,8 s; próba 50 000 nie skończyła się w 20 s.
- „Załącz plik” otwiera natywne okno wyboru. Sprawdzone 22.12 plikiem 80 KB, z Chrome cały czas na wierzchu: Cmd+Shift+G wysłane do procesu `com.apple.appkit.xpc.openAndSavePanelService` (gdy jest ich kilka, po kolei), ścieżka w `PathTextField`, Enter do tego samego procesu, kontrola zaznaczonego wiersza w `ListView`, potem `OKButton`.
- Muse bez otwartego okna (np. po restarcie) nie ma `AXWebArea`; `open -g -b com.meta.endo` otwiera okno w ok. 2 s, ale przenosi je na wierzch.
- Ustawienia → Ogólne → Użycie pokazuje plan, procent limitu tygodniowego i datę resetu.
- **Nowy czat zna treść innych czatów.** W przejrzanych zakładkach (Ogólne, Bezpieczna pamięć, Dostęp do systemu plików, Transfer danych, Uprawnienia) nie ma wyłącznika.

## Interfejs
```
ask-muse [exec] [PROMPT | -]        nowy czat, odpowiedź na stdout
  -r, --resume <id|--last>          kontynuacja
  -f, --file <ścieżka>              powtarzalne
      --prompt-file <ścieżka>
  -o, --output-format text|json|stream-json
      --json-schema <plik|json>
      --output-last-message <plik>
      --timeout <s>                 domyślnie 600
      --diff                        wynikiem ma być unified diff
      --apply                       jak --diff, plus nałożenie zmian
  -C, --cd <katalog>
ask-muse chats [--json]             lista czatów
ask-muse show <id> [--json]         treść czatu
ask-muse stop                       przerywa bieżącą odpowiedź
ask-muse usage [--json]             limit tygodniowy
ask-muse doctor                     uprawnienia, aplikacja, logowanie, rozpoznanie okna
ask-muse --version | --help
```
Stdout zawiera wyłącznie wynik, komunikaty idą na stderr.

`json`: `{"chat_id","text","structured","duration_ms","app_version","model":null,"context_isolated":false}`.
`stream-json`: linie `chat.started`, `turn.running`, `turn.completed` (z polami jak w `json`) lub `turn.failed`; bez tekstu na żywo.
Gdy ustawiono `OM_HARNESS_METADATA_FILE`, narzędzie zapisuje tam `provider: "meta-muse-app"`, `actualModel: null`, `fallbackReason: null`.

| Kod | Znaczenie |
|---|---|
| 0 | sukces |
| 1 | błąd ogólny lub nieudana odpowiedź |
| 2 | złe użycie |
| 3 | brak Dostępności, aplikacji lub logowania |
| 4 | nierozpoznane okno (np. po aktualizacji Muse) |
| 5 | Muse prosi o zgodę |
| 6 | limit wyczerpany |
| 7 | odpowiedź niezgodna ze schematem lub błędny diff |
| 124 | timeout |
| 130 | przerwane Ctrl+C (naciska „Zatrzymaj”) |

## Zachowanie
- **Kolejka:** blokada pliku w `~/.ask-muse/`; czas oczekiwania wlicza się do timeoutu, zakończony proces zwalnia blokadę. Po pracy powrót do poprzedniego widoku.
- **ID czatów:** `~/.ask-muse/chats.json` mapuje ID na ostatni znany tytuł. Po otwarciu zawsze sprawdzane jest ID w adresie. Czat spoza rejestru narzędzie odnajduje, otwierając kolejno wiersze listy.
- **`chats`** pokazuje tytuły, a ID tylko tam, gdzie jest znane.
- **Ochrona szkicu:** jeśli pole nowego czatu nie jest puste, narzędzie przerywa z kodem 4.
- **Koniec odpowiedzi:** „Zatrzymaj” zniknęło, pojawiła się nowa wiadomość Muse, a jej tekst jest stabilny przez ok. 1,5 s.
- **Pliki tekstowe** są wklejane z nazwą i ogranicznikami. Powyżej 10 000 znaków całość idzie jako jeden plik-załącznik.
- **Załączniki:** pierwszy krok budowy to dowód, że da się je wysłać. Jeśli nie, zapasem jest folder `~/.ask-muse/exchange` dodany **przez użytkownika** do „Dozwolonych folderów”; do tego czasu za duże wejście daje czytelny błąd.
- **Schemat JSON:** instrukcja w prompcie, lokalna walidacja, do 2 ponowień w tym samym czacie z treścią błędu, potem kod 7.
- **`--apply`:** wymaga repo git i plików z `-f`; diff może dotykać tylko tych plików; `git apply --check`, potem nałożenie. Bez commita.
- **Pamięć:** wyjście zawsze mówi `context_isolated: false`.
- **Język:** etykiety PL i EN w jednej tabeli; tam, gdzie się da, rozpoznawanie po strukturze i adresie.

## Ustalenia po sprawdzeniu projektu
Decyzje wykonawcy:
- **Timeout i Ctrl+C:** narzędzie naciska „Zatrzymaj”, zwalnia kolejkę i podaje `chat_id`, żeby dało się kontynuować.
- **Prośba o zgodę (kod 5):** zostaje otwarta w Muse do decyzji użytkownika; narzędzie podaje `chat_id` i zwalnia kolejkę. `--resume` tego czatu zwraca kod 5, dopóki prośba czeka.
- **Role** to gotowe prompty w skillu `delegate-to-muse`, nie osobne opcje CLI. Skill jest gotowy, gdy świeża sesja Claude sama użyje go do review i do diffa.
- **Schemat JSON:** wzorcem jest schemat wyniku review z harnessu. Walidator obsługuje słowa kluczowe z tego schematu oraz podstawowe typy, `enum`, `required`, `items`; nieobsługiwane słowo daje kod 2 przed wysłaniem pytania.
- **Testy na żywym koncie:** krótkie, nieszkodliwe pytania z prefiksem `[ask-muse test]`, najwyżej ok. 30 w całej budowie. Kod 5 testowany na zapisanym oknie; na żywo tylko z udziałem użytkownika. Etykiety EN oznaczone jako niesprawdzone.

Zatwierdzone:
- **Gdy użytkownik sam używa Muse:** narzędzie czeka, aż Muse skończy odpowiadać; przed każdym wpisaniem i wysłaniem sprawdza ID czatu; jeśli użytkownik przełączy czat, wraca do swojego raz, a przy kolejnym przełączeniu kończy z kodem 4. `stop` zatrzymuje tylko odpowiedzi uruchomione przez `ask-muse`.
- **Gdy załączniki zawiodą:** najpierw folder `exchange`; jeśli też zawiedzie, v1 wychodzi z tekstem do 10 000 znaków, bez obrazów i PDF-ów, a plan B (Chrome) jest osobną decyzją.

## Technicznie (decyzje wykonawcy, do poprawienia)
Swift, jeden program bez zależności, `~/.local/bin/ask-muse`. Warstwy: dostęp do okna, model ekranu Muse, przebieg rozmowy, CLI. Testy jednostkowe na zapisanych, zanonimizowanych drzewach okna (bez treści rozmów użytkownika) oraz krótki zestaw na żywej aplikacji, uruchamiany ręcznie.

## Kiedy uznajemy za gotowe
1. Claude wywołuje `ask-muse`, dostaje odpowiedź i kontynuuje ten sam czat po ID.
2. Dwa wywołania naraz kończą się poprawnie, jedno po drugim.
3. `--json-schema` ze schematem wyniku review zwraca poprawny JSON.
4. `--apply` poprawia błąd w przykładowym repo i odrzuca diff spoza listy plików.
5. Plik 80 KB trafia do Muse, które odczytuje z niego ukryte hasło.
6. Kody 3, 5, 7 i 124 są sprawdzone testem; szkic w głównym czacie jest nienaruszony.

## Ryzyka
Regulamin Muse nie mówi wprost o automatyzacji własnego konta, a warunków Meta AI nie udało się odczytać; Meta może zablokować dostęp (ryzyko zaakceptowane). Aktualizacja aplikacji może zmienić okno: `doctor` i kod 4 mają to wykryć. Ekran zablokowany, okno zamknięte i zminimalizowane: niesprawdzone, do ustalenia w budowie.

## Ustalenia z budowy (22 grudnia 2026)

- **Wierność tekstu.** macOS zamienia w polu wiadomości `"x"` na `„x”`. Narzędzie porównuje wpisany tekst z oryginałem; gdy się różni, dane (`<file>`, `<stdin>`, schemat) idą jako załącznik, a polecenie zostaje wpisane. Dopiero gdy samego polecenia nie da się wpisać wiernie, ono też idzie jako plik. Muse potrafi odmówić wykonania poleceń znalezionych w pliku, dlatego to ostateczność.
- **Pełna odpowiedź.** Zasłonięte okno przestaje odsłaniać tekst odpowiedzi, więc przed odczytem czat jest otwierany ponownie. Dotyczy to też `show`.
- **Załączniki.** Tuż przed wysłaniem liczba załączników musi się zgadzać. Cudze załączniki i szkice nie są wysyłane ani usuwane.
- **Okno.** Ukryte lub zminimalizowane okno jest na czas pracy pokazywane, a potem chowane.
- **Zgoda.** Kod 5 zwracany jest od razu, także gdy na zgodę czeka czat otwarty przed wywołaniem.
- **`--apply`.** Pliki muszą leżeć w katalogu roboczym (`-C`); inaczej kod 2, zanim cokolwiek zostanie wysłane.
- **`chats`.** ID jest podawane tylko przy dokładnym i jedynym tytule. W innym razie `-`.
- **Niesprawdzone na żywo:** prośba o zgodę, wyczerpany limit, angielski interfejs, zablokowany ekran.
