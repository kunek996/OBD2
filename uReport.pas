unit uReport;

{ Raporty ewidencji przebiegu pojazdu (art. 86a ust. 7 ustawy o VAT):
  - CSV (do Excela),
  - HTML (do wydruku / zapisu jako PDF),
  - zwykły tekst (do udostępnienia mailem lub komunikatorem). }

interface

uses
  System.SysUtils, System.Classes, System.IOUtils, uDb, uCommon;

type
  TReportInfo = record
    Plate: string;            // numer rejestracyjny
    Vehicle: string;          // marka / model
    Driver: string;
    PeriodFrom: TDateTime;    // pierwszy dzień okresu
    PeriodTo: TDateTime;      // ostatni dzień okresu
    EvidenceStart: TDateTime; // dzień rozpoczęcia prowadzenia ewidencji
    EvidenceStartOdo: Integer;
    OdoAtStart: Integer;      // stan licznika na początek okresu
    OdoAtEnd: Integer;        // stan licznika na koniec okresu
  end;

function BuildCsv(const AInfo: TReportInfo; const ATrips: TArray<TTrip>): string;
function BuildHtml(const AInfo: TReportInfo; const ATrips: TArray<TTrip>): string;
function BuildText(const AInfo: TReportInfo; const ATrips: TArray<TTrip>): string;
function ExportDir: string;

implementation

function TotalKm(const ATrips: TArray<TTrip>): Integer;
var
  T: TTrip;
begin
  Result := 0;
  for T in ATrips do
    Inc(Result, T.Km);
end;

function DriverOf(const T: TTrip; const AInfo: TReportInfo): string;
begin
  Result := T.Driver;
  if Result = '' then
    Result := AInfo.Driver;
end;

function BuildCsv(const AInfo: TReportInfo; const ATrips: TArray<TTrip>): string;
var
  SB: TStringBuilder;
  T: TTrip;
begin
  SB := TStringBuilder.Create;
  try
    SB.AppendLine('Ewidencja przebiegu pojazdu');
    SB.AppendLine('Numer rejestracyjny;' + CsvField(AInfo.Plate));
    SB.AppendLine('Pojazd;' + CsvField(AInfo.Vehicle));
    SB.AppendLine('Okres;' + FmtDate(AInfo.PeriodFrom) + ' - ' + FmtDate(AInfo.PeriodTo));
    SB.AppendLine('Rozpoczęcie ewidencji;' + FmtDate(AInfo.EvidenceStart) + ';stan licznika;' +
      IntToStr(AInfo.EvidenceStartOdo));
    SB.AppendLine('Stan licznika na początek okresu;' + IntToStr(AInfo.OdoAtStart));
    SB.AppendLine('Stan licznika na koniec okresu;' + IntToStr(AInfo.OdoAtEnd));
    SB.AppendLine('');
    SB.AppendLine('Nr wpisu;Data;Cel wyjazdu;Opis trasy (skąd - dokąd);Liczba km;Kierowca;Licznik start;Licznik koniec');
    for T in ATrips do
      SB.AppendLine(Format('%d;%s;%s;%s;%d;%s;%d;%d',
        [T.Nr, FmtDate(T.StartTime), CsvField(T.Purpose), CsvField(T.Route), T.Km,
         CsvField(DriverOf(T, AInfo)), T.StartOdo, T.EndOdo]));
    SB.AppendLine('');
    SB.AppendLine('Liczba przejechanych km w okresie;' + IntToStr(TotalKm(ATrips)));
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function BuildHtml(const AInfo: TReportInfo; const ATrips: TArray<TTrip>): string;
var
  SB: TStringBuilder;
  T: TTrip;
begin
  SB := TStringBuilder.Create;
  try
    SB.Append('<!DOCTYPE html><html lang="pl"><head><meta charset="utf-8">');
    SB.Append('<title>Ewidencja przebiegu ' + HtmlEsc(AInfo.Plate) + '</title>');
    SB.Append('<style>body{font-family:Arial,sans-serif;font-size:12px;margin:24px}' +
      'h1{font-size:18px}table{border-collapse:collapse;width:100%}' +
      'th,td{border:1px solid #444;padding:4px 6px;vertical-align:top}th{background:#eee}' +
      'td.n{text-align:right}.sig{margin-top:40px}</style></head><body>');
    SB.Append('<h1>Ewidencja przebiegu pojazdu</h1>');
    SB.Append('<p>Numer rejestracyjny: <b>' + HtmlEsc(AInfo.Plate) + '</b>');
    if AInfo.Vehicle <> '' then
      SB.Append(' &nbsp; Pojazd: ' + HtmlEsc(AInfo.Vehicle));
    SB.Append('<br>Okres: ' + FmtDate(AInfo.PeriodFrom) + ' – ' + FmtDate(AInfo.PeriodTo));
    SB.Append('<br>Dzień rozpoczęcia prowadzenia ewidencji: ' + FmtDate(AInfo.EvidenceStart) +
      ', stan licznika: ' + IntToStr(AInfo.EvidenceStartOdo) + ' km');
    SB.Append('<br>Stan licznika na początek okresu: ' + IntToStr(AInfo.OdoAtStart) +
      ' km, na koniec okresu: ' + IntToStr(AInfo.OdoAtEnd) + ' km</p>');
    SB.Append('<table><tr><th>Nr wpisu</th><th>Data</th><th>Cel wyjazdu</th>' +
      '<th>Opis trasy (skąd – dokąd)</th><th>Liczba km</th><th>Imię i nazwisko kierującego</th></tr>');
    for T in ATrips do
      SB.Append(Format('<tr><td class="n">%d</td><td>%s</td><td>%s</td><td>%s</td><td class="n">%d</td><td>%s</td></tr>',
        [T.Nr, FmtDate(T.StartTime), HtmlEsc(T.Purpose), HtmlEsc(T.Route), T.Km,
         HtmlEsc(DriverOf(T, AInfo))]));
    SB.Append('</table>');
    SB.Append('<p>Liczba przejechanych kilometrów w okresie: <b>' + IntToStr(TotalKm(ATrips)) + ' km</b></p>');
    SB.Append('<p class="sig">Potwierdzam zgodność wpisów: ...........................................</p>');
    SB.Append('</body></html>');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function BuildText(const AInfo: TReportInfo; const ATrips: TArray<TTrip>): string;
var
  SB: TStringBuilder;
  T: TTrip;
begin
  SB := TStringBuilder.Create;
  try
    SB.AppendLine('Ewidencja przebiegu – ' + AInfo.Plate);
    SB.AppendLine('Okres: ' + FmtDate(AInfo.PeriodFrom) + ' – ' + FmtDate(AInfo.PeriodTo));
    SB.AppendLine('Licznik: ' + IntToStr(AInfo.OdoAtStart) + ' → ' + IntToStr(AInfo.OdoAtEnd) + ' km');
    SB.AppendLine('');
    for T in ATrips do
      SB.AppendLine(Format('%d. %s | %s | %s | %d km | %s',
        [T.Nr, FmtDate(T.StartTime), T.Purpose, T.Route, T.Km, DriverOf(T, AInfo)]));
    SB.AppendLine('');
    SB.AppendLine('Razem: ' + IntToStr(TotalKm(ATrips)) + ' km');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function ExportDir: string;
begin
{$IFDEF ANDROID}
  // Katalog aplikacji na pamięci współdzielonej: Android/data/<pakiet>/files
  // – nie wymaga uprawnień, widoczny po podłączeniu telefonu kablem USB.
  Result := TPath.GetPublicPath;
{$ELSE}
  Result := TPath.Combine(TPath.GetDocumentsPath, 'GarazOBD');
{$ENDIF}
  ForceDirectories(Result);
end;

end.
