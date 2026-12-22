# ask-muse

Rozmowa z darmowym [Muse](https://muse.ai) (Meta) z terminala, ze skryptów i z agentów, w stylu `codex exec` i `agy -p`.
Działa przez sieć: bez otwartego okna i bez zabierania fokusu. Tylko macOS.

```sh
ask-muse "Wyjaśnij CAP w 3 zdaniach" </dev/null
git diff | ask-muse "Zrób review tego diffa"
```

Możesz zaczynać i wznawiać czaty, dołączać pliki, dostać odpowiedź jako tekst albo JSON zgodny ze schematem i poprosić o gotową poprawkę do kodu.

## Zanim zaczniesz

- **To nieoficjalne narzędzie**, niezwiązane z Metą. Meta może zmienić działanie Muse albo zablokować konto. Używasz na własne ryzyko.
- **Tylko użytek osobisty i niekomercyjny.** Tak mówią [zasady tokenu](https://gadgets.muse.ai/sdk-terms), z którego korzysta tryb sieciowy. Nie wysyłaj kodu firmy ani klientów.
- **Wszystko, co wyślesz, trafia na serwery Mety.** Nie dołączaj haseł, kluczy ani plików `.env`.
- **Każdy używa własnego konta i własnego tokenu.** Nie udostępniaj swojego.
- **Muse pamięta inne czaty.** Nowy czat nie jest czystym kontekstem.

## Instalacja

Potrzebujesz:

- macOS 15 lub nowszego i konta Muse z aplikacją na telefonie (do sparowania)
- Swift 6: Xcode albo `xcode-select --install`
- [Node.js](https://nodejs.org) 22.18 lub nowszego i [Bun](https://bun.sh)
- najlepiej także aplikacji Muse na Macu: budzi uśpione Muse (`--wake`) i jest potrzebna do `--engine app`

### 1. Pobierz oba repozytoria obok siebie

`muse-client` to biblioteka do połączenia z Muse, w wersji z naszymi poprawkami.

```sh
git clone https://github.com/danielkoczula/ask-muse
git clone -b ask-muse https://github.com/danielkoczula/muse-client
(cd muse-client && bun install --frozen-lockfile --ignore-scripts)
```

### 2. Sparuj Maca z Muse (raz)

1. Utwórz token na https://gadgets.muse.ai/settings/sdk-tokens.
2. W aplikacji Muse na telefonie włącz tryb dewelopera w ustawieniach urządzeń (**Settings > Devices > Developer mode**).
3. Uruchom na Macu, wklej token i pozwól na dostęp do Bluetooth:
   ```sh
   (cd muse-client && bun run cli pair)
   ```
4. Na telefonie wybierz **Podłącz urządzenie** (Add Device), potem `MG-mac`, a przy Wi-Fi **Use current connection**.
5. Poczekaj w terminalu na `Paired successfully`.

Token i dane parowania zostają w `~/Library/Application Support/MuseGadgetPair/`. Nie pokazuj ich nikomu.

### 3. Zainstaluj i sprawdź

```sh
cd ask-muse
./install.sh
ask-muse doctor
```

Jeśli terminal nie zna polecenia `ask-muse`, dodaj do `~/.zshrc` linię `export PATH="$HOME/.local/bin:$PATH"` i otwórz nowe okno.

Jeśli używasz Claude Code, instalator podłączy też skill `delegate-to-muse`: wystarczy wtedy powiedzieć „zapytaj Muse”. Skill jest dowiązaniem do tego folderu, więc po przeniesieniu repozytorium uruchom `./install.sh` ponownie.

**Aktualizacja:** `git pull` w obu repozytoriach, `bun install` w `muse-client` jak wyżej i `./install.sh`.

## Użycie

```sh
ask-muse "Pytanie" </dev/null                                  # nowy czat
ask-muse -r --last "A teraz przykład" </dev/null               # ostatni czat
ask-muse -r "fragment tytułu" "Wróćmy do tego" </dev/null      # czat po tytule lub ID
ask-muse chats                                                 # lista czatów
ask-muse -f raport.pdf "Streść" </dev/null                     # plik, można kilka razy
ask-muse -o json --json-schema schemat.json -f a.py "Oceń" </dev/null
ask-muse -C repo --diff  -f src/a.py "Popraw błąd" </dev/null  # tylko pokazuje zmiany
ask-muse -C repo --apply -f src/a.py "Popraw błąd" </dev/null  # wprowadza je, bez commita
```

`</dev/null` jest potrzebne w skryptach i agentach: bez tego narzędzie może czekać na dane z wejścia. Wszystkie opcje: `ask-muse --help`.

Zwykle odpowiedź przychodzi po 4–10 s. Darmowe konto ma limit tygodniowy.

### Kody wyjścia

| Kod | Znaczenie |
|---|---|
| 0 | sukces |
| 1 | brak odpowiedzi lub inny błąd |
| 2 | złe użycie |
| 3 | brak połączenia, brak parowania albo Muse śpi |
| 4 | nierozpoznane okno (tylko `--engine app`) |
| 5 | Muse prosi o zgodę; zdecyduj w aplikacji |
| 6 | limit wyczerpany |
| 7 | zły JSON lub diff |
| 124 | przekroczony czas |
| 130 | przerwane |

## Gdy coś nie działa

- **„Muse śpi”.** Muse zasypia, gdy nikt z niego nie korzysta, a sparowane urządzenie nie ma prawa go obudzić ([zgłoszenie u Mety](https://github.com/meta/muse-gadget-sdk/issues/701)). Otwórz na chwilę aplikację Muse albo dodaj `--wake`: narzędzie samo ją otworzy i zamknie po połączeniu, jeśli wcześniej nie działała. Okno może mignąć na wierzchu.
- **„Mac nie jest sparowany z Muse”.** Wróć do kroku 2 instalacji.
- **Po przerwaniu lub przekroczeniu czasu** Muse pisze dalej. Odpowiedź odczytasz przez `ask-muse show <id>`.
- **Coś innego:** `ask-muse doctor`.

## Warto wiedzieć

- `ask-muse` niczego nie kasuje. Czaty zostają w Muse, a ich ID i tytuły w `~/.ask-muse/chats.json`.
- `chats` pokazuje tylko czaty założone przez `ask-muse`, a `show` najnowsze zdarzenia czatu (do 50).
- Gdy Muse proponuje gotowe odpowiedzi, są pod tekstem jako lista, a w JSON w polu `options`. Wybierasz, wysyłając treść opcji: `ask-muse -r <id> "treść"`.
- Obrazy, pliki i linki od Muse są opisane pod odpowiedzią, a w JSON w polu `cards`. Samych obrazów i plików nie da się tą drogą pobrać; otwórz je w aplikacji.
- `stream-json` podaje postęp i gotową odpowiedź, bez tekstu na żywo.

## Tryb zapasowy: okno aplikacji

`--engine app` steruje oknem Muse na Macu. Nie wymaga parowania, ale zabiera fokus i nigdy nie włącza się sam.

| | `net` (domyślny) | `app` |
|---|---|---|
| Wywołania naraz | wiele (jedno na czat) | jedno, reszta czeka |
| Formatowanie | pełny Markdown | bez pogrubień i kursywy |
| Pliki | tekst, PNG, JPG, GIF, WebP, PDF; do 2 MB sztuka, 4 MB razem | także HEIC |
| Lista czatów | założone przez `ask-muse` | wszystkie z okna |
| Limit tygodniowy | niedostępny | `ask-muse usage --engine app` |
| Przerwanie | kończy tylko czekanie | zatrzymuje odpowiedź |

Wymaga zalogowanej aplikacji Muse z polskim interfejsem i uprawnienia Dostępność dla Twojego terminala. Sprawdzone z Muse 18.2; angielski interfejs jest dodany, ale niesprawdzony. Kontrola: `ask-muse doctor --engine app`.

## Użycie w harnessie

Muse nadaje się na niezależnego reviewera. Przykład dla harnessu, który uruchamia zewnętrzne polecenia:

```json
{
  "adapter": "command", "family": "meta-muse", "model": "muse", "roles": ["reviewer"], "timeoutMs": 600000,
  "commands": {
    "probe": ["ask-muse", "--version"],
    "review": ["ask-muse", "--timeout", "570", "--json-schema", "{schemaFile}", "--prompt-file", "{promptFile}"]
  }
}
```

## Odinstalowanie

```sh
(cd ../muse-client && bun run cli unpair)   # usuwa dane parowania z Maca
rm -r ~/.local/bin/ask-muse ~/.local/libexec/ask-muse ~/.ask-muse
rm ~/.claude/skills/delegate-to-muse        # jeśli skill był podłączony
```

## Rozwój

```sh
swift test
node --test bridge/*.test.ts
```

Testy nie łączą się z Muse. Program jest w `Sources/`, moduł sieciowy w `bridge/`, a notatki z budowy w `docs/superpowers/`.

## Licencja

[MIT](LICENSE). Obejmuje kod tego repozytorium. `muse-client` ma własną licencję (Apache 2.0), a korzystanie z Muse podlega zasadom Mety opisanym na początku.
