# Garaż OBD – kilometrówka, OBD2 i koszty auta (Delphi 10.4, Android)

Aplikacja na własny telefon z Androidem:

- **Trasa** – START/STOP przejazdu, dystans liczony z GPS, „skąd/dokąd” uzupełniane automatycznie (geokoder), przypomnienia o OC, przeglądzie i wymianie oleju.
- **OBD** – połączenie z adapterem ELM327 (Bluetooth) i dwie podzakładki:
  - **Na żywo** – rozpoznawanie biegu z podpowiedzią zmiany, obroty, prędkość, temperatury (płyn, olej, powietrze, otoczenie), obciążenie, przepustnica, spalanie chwilowe, poziom paliwa, napięcie, przebieg z ECU.
  - **Diagnoza** – VIN, odczyt i kasowanie kodów błędów z opisami po polsku, gotowość do przeglądu (autotesty), korekty paliwa, pętla lambda, zapłon, ciśnienie w kolektorze, sondy lambda, katalizator, dystans i liczba rozgrzań od skasowania błędów, lista danych udostępnianych przez auto.
- **Ewidencja** – lista przejazdów z miesiąca, edycja, ręczne dodawanie, eksport do CSV i HTML (do wydruku jako PDF) zgodny z wymaganiami ewidencji przebiegu (art. 86a ust. 7 ustawy o VAT) oraz udostępnianie zestawienia (np. mailem do księgowej).
- **Koszty** – tankowania i wydatki, średnie spalanie metodą „do pełna”, koszt 1 km.
- **Opcje** – numer rejestracyjny, pojazd, paliwo, pojemność silnika i korekta spalania, liczba biegów, kierowca, data i stan licznika na start ewidencji, przypomnienia, wybór adaptera.

## Uruchomienie

1. Otwórz `GarazOBD.dproj` w Delphi 10.4.
2. W Project Manager wybierz platformę **Android 64-bit** (lub Android 32-bit dla starych telefonów).
3. Podłącz telefon kablem USB z włączonym „Debugowaniem USB” i naciśnij **F9**.
   APK bez podłączania telefonu: *Project → Deploy GarazOBD* → plik w `Android64\Debug\GarazOBD\bin\`.
4. Przy instalacji Play Protect może ostrzec, że aplikacja jest „dla starszej wersji Androida” – wybierz *Zainstaluj mimo to* (Delphi 10.4 buduje z targetSdk 29).
5. Do szybkich testów interfejsu bez telefonu możesz uruchomić platformę **Windows 32-bit**.

## Adapter OBD2

- Potrzebny jest **ELM327 na klasycznym Bluetooth** (profil SPP). Wersje BLE (dla iPhone’a) i WiFi nie będą działać z tym kodem.
- Najpierw sparuj adapter w ustawieniach Bluetooth telefonu (PIN zwykle `1234` lub `0000`), potem w zakładce **Opcje** wybierz go z listy i zapisz.
- Zapłon musi być włączony. Kasowanie błędów przy wyłączonym silniku.
- Jeśli automatyczne szukanie protokołu zawiedzie, aplikacja próbuje kolejno wszystkich protokołów (zaczynając od CAN 500 kb/s) i zapamiętuje ten, który zadziałał. Przy braku odpowiedzi komunikat podpowiada przyczynę na podstawie napięcia w gnieździe OBD.

## Spalanie, olej i diagnoza

- **Spalanie chwilowe** pochodzi z jednego z trzech źródeł (aplikacja sama wybiera najlepsze):
  1. sterownik podaje je wprost (PID 5E),
  2. przepływomierz powietrza MAF (PID 10) – benzyna/LPG,
  3. ciśnienie w kolektorze ssącym (PID 0B), obroty i temperatura powietrza – dla aut bez przepływomierza (lista „Co udostępnia Twoje auto” na zakładce Diagnoza pokazuje, czy auto ma MAF). Wymaga wpisania **pojemności silnika** w Opcjach. To szacunek (sprawność napełniania przyjęta 0,8) – porównaj go z tankowaniem do pełna i ustaw **korektę spalania** (np. 110%).
  
  Przy hamowaniu silnikiem (noga z gazu, obroty powyżej 1500) spalanie spada do zera, bo sterownik odcina wtrysk. Dla diesla bez PID 5E spalania nie da się wyliczyć.
- **Temperatura oleju** – jeśli auto udostępnia PID 5C, pokazywany jest odczyt. W przeciwnym razie kafelek „Olej – szacunek” liczy ją z temperatury płynu jako wolniej nagrzewający się układ (stała czasowa ok. 7 min: olej osiąga ~80 °C po 15–20 min jazdy). Niebieski kafelek = olej poniżej 70 °C, bez wysokich obrotów. **Ciśnienia oleju** standard OBD nie przewiduje (zwykle jest tylko włącznik kontrolki).
- **Diagnoza** – parametry z tej podzakładki są odpytywane tylko, gdy jest widoczna (po 3 na cykl), żeby nie spowalniać obrotów i prędkości potrzebnych do rozpoznawania biegu. Kafelki parametrów, których auto nie udostępnia, pokazują „brak”. Gotowość do przeglądu odświeża się co ok. minutę i po odczycie/kasowaniu błędów.

## Rozpoznawanie biegu

Na zakładce **OBD** duży wskaźnik pokazuje bieg, na którym jedziesz, wraz z podpowiedzią („▲ Wrzuć 4”, „▼ Zredukuj na 3”, „Bieg w sam raz”).

- Bieg liczony jest ze stosunku **obroty / prędkość** – na danym biegu jest on stały. Przełożeń nie trzeba wpisywać: aplikacja uczy się ich sama podczas jazdy z podłączonym OBD i zapamiętuje je w bazie.
- W **Opcjach** ustaw liczbę biegów do przodu (domyślnie 5). Tam też widać nauczone przełożenia i jest przycisk *Ucz się biegów od nowa* (po zmianie auta albo opon).
- Zwykle wystarcza kilkanaście minut normalnej jazdy (miasto + trasa). Dopóki nauka nie jest pewna, wskaźnik pokazuje „—” zamiast zgadywać.
- Przy wciśniętym sprzęgle, na luzie i na postoju bieg nie jest pokazywany.
- Podpowiedzi są nastawione na jazdę ekonomiczną: „wyżej” powyżej ~2800 obr/min (diesel ~2300) przy lekkim gazie, „niżej” poniżej ~1300 obr/min (diesel ~1200) przy dużym obciążeniu. Przy mocnym przyspieszaniu podpowiedź się nie pojawia.
- W automatach działa tylko orientacyjnie (poślizg przekładni hydrokinetycznej zaburza stosunek obrotów do prędkości).

## Struktura

| Plik | Zawartość |
|---|---|
| `uMain.pas` | formularz i cały interfejs (budowany w kodzie), GPS, logika zakładek |
| `uObd.pas` | wątek komunikacji z ELM327, dekodowanie PID-ów, gotowości i VIN, kody DTC ze słownikiem opisów, spalanie z MAP, szacunek temperatury oleju |
| `uDb.pas` | baza SQLite (FireDAC): ustawienia, przejazdy, wydatki |
| `uReport.pas` | eksport ewidencji: CSV, HTML, tekst |
| `uGear.pas` | rozpoznawanie biegu (samouczące się przełożenia) i podpowiedzi zmiany biegu |
| `uCommon.pas` | formatowanie (polski format liczb i dat), parsowanie, odległość GPS |

Dane: baza `garaz.db` w prywatnym katalogu aplikacji. Eksport: `Android/data/pl.garazobd.app/files` (widoczne po podłączeniu telefonu kablem do komputera).

## Ograniczenia (świadome uproszczenia MVP)

- Przejazd liczy się, gdy aplikacja jest na ekranie (ekran pozostaje włączony). Śledzenie w tle wymagałoby usługi Androida (foreground service) – to dobry następny krok.
- Przebieg z ECU (PID A6) podaje tylko część nowszych aut. W pozostałych licznik = licznik startowy + dystans z GPS (możesz go poprawić w edytorze przejazdu).
- Spalanie liczone z ciśnienia w kolektorze jest szacunkiem (±10–15% bez korekty). Diesel tylko, jeśli auto udostępnia PID 5E.
- Dane własne producenta (np. Fiat: moduł nadwozia, licznik) nie są odczytywane – nie są publicznie opisane.
- Uzupełnianie „skąd/dokąd” wymaga internetu i usług Google na telefonie.
- Publikacja w Google Play wymagałaby wyższego targetSdk i nowych uprawnień Bluetooth (Android 12+). Do użytku na własnym telefonie nie jest to potrzebne.
