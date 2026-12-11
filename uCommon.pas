unit uCommon;

{ Wspólne funkcje pomocnicze: formatowanie liczb i dat (polski format),
  parsowanie liczb wpisanych przez użytkownika, odległość GPS, escape HTML. }

interface

uses
  System.SysUtils, System.Math, System.Sensors;

const
  MonthNames: array[1..12] of string = (
    'styczeń', 'luty', 'marzec', 'kwiecień', 'maj', 'czerwiec',
    'lipiec', 'sierpień', 'wrzesień', 'październik', 'listopad', 'grudzień');

var
  FS: TFormatSettings; // polski format: przecinek dziesiętny, data dd.mm.rrrr

function ParseNum(const S: string; out V: Double): Boolean;
function ParseIntDef(const S: string; ADefault: Integer): Integer;
function FmtNum(V: Double; ADecimals: Integer = 1): string;
function FmtMoney(V: Double): string;
function FmtDate(D: TDateTime): string;
function FmtDateTime(D: TDateTime): string;
function FmtDuration(ASeconds: Int64): string;
function DateToIso(D: TDateTime): string;
function IsoToDate(const S: string; ADefault: TDateTime): TDateTime;
function HaversineM(const A, B: TLocationCoord2D): Double;
function HtmlEsc(const S: string): string;
function CsvField(const S: string): string;

implementation

function ParseNum(const S: string; out V: Double): Boolean;
var
  T: string;
begin
  T := Trim(S).Replace(' ', '').Replace(',', '.');
  Result := (T <> '') and TryStrToFloat(T, V, TFormatSettings.Invariant);
end;

function ParseIntDef(const S: string; ADefault: Integer): Integer;
var
  V: Double;
begin
  if ParseNum(S, V) then
    Result := Round(V)
  else
    Result := ADefault;
end;

function FmtNum(V: Double; ADecimals: Integer): string;
begin
  if IsNan(V) then
    Exit('—');
  if ADecimals <= 0 then
    Result := FormatFloat('0', V, FS)
  else
    Result := FormatFloat('0.' + StringOfChar('0', ADecimals), V, FS);
end;

function FmtMoney(V: Double): string;
begin
  Result := FormatFloat('#,##0.00', V, FS) + ' zł';
end;

function FmtDate(D: TDateTime): string;
begin
  Result := FormatDateTime('dd.mm.yyyy', D, FS);
end;

function FmtDateTime(D: TDateTime): string;
begin
  Result := FormatDateTime('dd.mm.yyyy hh:nn', D, FS);
end;

function FmtDuration(ASeconds: Int64): string;
begin
  Result := Format('%.2d:%.2d:%.2d', [ASeconds div 3600, (ASeconds div 60) mod 60, ASeconds mod 60]);
end;

function DateToIso(D: TDateTime): string;
begin
  Result := FormatDateTime('yyyy-mm-dd', D);
end;

function IsoToDate(const S: string; ADefault: TDateTime): TDateTime;
var
  Y, M, D: Integer;
begin
  Result := ADefault;
  if Length(S) <> 10 then
    Exit;
  Y := StrToIntDef(Copy(S, 1, 4), 0);
  M := StrToIntDef(Copy(S, 6, 2), 0);
  D := StrToIntDef(Copy(S, 9, 2), 0);
  if not TryEncodeDate(Y, M, D, Result) then
    Result := ADefault;
end;

function HaversineM(const A, B: TLocationCoord2D): Double;
const
  R = 6371000.0; // promień Ziemi w metrach
var
  DLat, DLon, La1, La2, H: Double;
begin
  DLat := DegToRad(B.Latitude - A.Latitude);
  DLon := DegToRad(B.Longitude - A.Longitude);
  La1 := DegToRad(A.Latitude);
  La2 := DegToRad(B.Latitude);
  H := Sqr(Sin(DLat / 2)) + Cos(La1) * Cos(La2) * Sqr(Sin(DLon / 2));
  Result := 2 * R * ArcSin(Min(1.0, Sqrt(H)));
end;

function HtmlEsc(const S: string): string;
begin
  Result := S.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;');
end;

function CsvField(const S: string): string;
begin
  Result := '"' + S.Replace('"', '""') + '"';
end;

initialization
  FS := TFormatSettings.Invariant;
  FS.DecimalSeparator := ',';
  FS.ThousandSeparator := ' ';
  FS.DateSeparator := '.';
  FS.TimeSeparator := ':';
  FS.ShortDateFormat := 'dd.mm.yyyy';
  FS.ShortTimeFormat := 'hh:nn';

end.
