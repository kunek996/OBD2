unit uObd;

{ Komunikacja z adapterem ELM327 przez klasyczny Bluetooth (profil SPP).

  Cała komunikacja działa w osobnym wątku (TObdClient), a wyniki trafiają
  do wątku głównego przez TThread.Queue, więc interfejs nigdy się nie blokuje.

  Użycie:
    FObd := TObdClient.Create('OBDII', fkPetrol);
    FObd.OnStatus := ...; FObd.OnData := ...; FObd.OnDtc := ...;
    FObd.OnTerminate := ...;   // tu wyzeruj referencję – wątek sam się zwalnia
    FObd.Start;
  Rozłączenie: FObd.Terminate; FObd := nil;  (FreeOnTerminate = True)
  Każde zdarzenie dostaje Sender = wątek, więc formularz może zignorować
  komunikaty spóźnione z wątku, od którego już się odłączył. }

interface

uses
  System.SysUtils, System.Classes, System.Math, System.SyncObjs, System.Bluetooth;

type
  TObdValues = record
    Rpm: Double;          // obr/min
    SpeedKmh: Double;     // km/h
    CoolantC: Double;     // temperatura płynu chłodzącego
    IntakeC: Double;      // temperatura powietrza dolotowego
    LoadPct: Double;      // obciążenie silnika %
    ThrottlePct: Double;  // położenie przepustnicy %
    FuelLevelPct: Double; // poziom paliwa %
    MafGs: Double;        // przepływ powietrza g/s
    Voltage: Double;      // napięcie akumulatora (ATRV)
    OdometerKm: Double;   // przebieg z ECU (PID A6 – tylko nowsze auta)
    FuelLph: Double;      // spalanie chwilowe l/h
    FuelL100: Double;     // spalanie chwilowe l/100 km
    OilC: Double;         // temperatura oleju (PID 5C – udostępnia ją niewiele aut)
    AmbientC: Double;     // temperatura otoczenia
    MapKpa: Double;       // ciśnienie w kolektorze ssącym
    BaroKpa: Double;      // ciśnienie atmosferyczne
    TimingDeg: Double;    // wyprzedzenie zapłonu [° przed GMP]
    StftPct: Double;      // krótkoterminowa korekta paliwa
    LtftPct: Double;      // długoterminowa korekta paliwa
    FuelSystem: Integer;  // stan pętli lambda (PID 03, bajt A); -1 = brak danych
    O2Volt1: Double;      // sonda lambda przed katalizatorem
    O2Volt2: Double;      // sonda lambda za katalizatorem
    CatTempC: Double;     // temperatura katalizatora (wyliczana przez sterownik)
    EcuVolt: Double;      // napięcie zasilania sterownika
    RunTimeS: Double;     // czas od uruchomienia silnika
    DistMilKm: Double;    // dystans przejechany z zapaloną kontrolką
    DistClearKm: Double;  // dystans od skasowania błędów
    WarmupsClear: Double; // liczba rozgrzań silnika od skasowania błędów
    procedure Clear;
  end;

  TObdState = (osDisconnected, osConnecting, osConnected, osError);
  TFuelKind = (fkPetrol, fkDiesel, fkLpg);
  // skąd pochodzi spalanie chwilowe
  TFuelMethod = (fmNone, fmEcu, fmMaf, fmMap, fmMapNoCc);

  TPidSet = set of Byte;

  TObdMonitor = record
    Name: string;
    Complete: Boolean;
  end;

  // PID 01: kontrolka, liczba błędów i stan autotestów (gotowość do przeglądu)
  TObdReadiness = record
    Valid: Boolean;
    MilOn: Boolean;
    DtcCount: Integer;
    Diesel: Boolean;
    Monitors: TArray<TObdMonitor>;  // tylko testy obsługiwane przez auto
    function Incomplete: Integer;
  end;

  TObdInfo = record
    Protocol: string;
    Vin: string;
    Supported: TPidSet;
    FuelMethod: TFuelMethod;
    Readiness: TObdReadiness;
  end;

  // Szacunek temperatury oleju, gdy auto jej nie podaje. Olej nagrzewa się wolniej
  // niż płyn chłodzący, więc liczymy go jako „opóźnioną” temperaturę płynu.
  TOilEstimator = record
  private
    FTemp: Double;
    FLastMs: Cardinal;
  public
    procedure Reset;
    function Update(ACoolantC: Double; ANowMs: Cardinal): Double;
    property Temp: Double read FTemp;
  end;

  TObdStatusEvent = procedure(Sender: TObject; AState: TObdState; const AMsg: string) of object;
  TObdDataEvent = procedure(Sender: TObject; const AValues: TObdValues) of object;
  TObdDtcEvent = procedure(Sender: TObject; const ACodes: TArray<string>; const AInfo: string) of object;
  TObdInfoEvent = procedure(Sender: TObject; const AInfo: TObdInfo) of object;

  TObdClient = class(TThread)
  private const
    SPP_UUID = '{00001101-0000-1000-8000-00805F9B34FB}';
    CMD_READ_DTC = 1;
    CMD_CLEAR_DTC = 2;
  private
    FDeviceName: string;
    FFuel: TFuelKind;
    FSocket: TBluetoothSocket;
    FPending: Integer;
    FSupported: array[0..255] of Boolean;
    FIsCan: Boolean;
    FValues: TObdValues;
    FOnStatus: TObdStatusEvent;
    FOnData: TObdDataEvent;
    FOnDtc: TObdDtcEvent;
    FPreferredProtocol: string;
    FProtocol: string;
    FAdapterInfo: string;
    FOnInfo: TObdInfoEvent;
    FInfo: TObdInfo;
    FEngineCc: Integer;
    FFuelFactor: Double;
    FFuelMethod: TFuelMethod;
    FDiagMode: Boolean;
    FDiagPids: TArray<Byte>;
    FDiagIdx: Integer;
    FThrottleMin: Double;
    procedure PostStatus(AState: TObdState; const AMsg: string);
    procedure PostData;
    procedure PostDtc(const ACodes: TArray<string>; const AInfo: string);
    procedure PostInfo;
    function OpenSocket: Boolean;
    procedure CloseSocket;
    function TryProtocol(const AProto: string; out AResp, AData: string): Boolean;
    function ReadVoltage: Double;
    function NoEcuMessage(const ALastResp: string): string;
    procedure MarkSupported(ABase: Integer; const B: TBytes);
    function Query01(APid: Byte; out B: TBytes): Boolean;
    procedure PollPid(APid: Byte);
    procedure ReadReadiness;
    procedure ReadDtc;
    procedure ClearDtc;
  protected
    procedure Execute; override;
    // wirtualne, żeby test mógł podstawić symulowany adapter
    function Send(const ACmd: string; ATimeoutMs: Cardinal = 1500): string; virtual;
    function InitAdapter: Boolean;
    procedure ReadVehicleInfo;
    procedure PollCycle(ACycle: Integer);
    property Values: TObdValues read FValues;
  public
    constructor Create(const ADeviceName: string; AFuel: TFuelKind);
    procedure RequestReadDtc;
    procedure RequestClearDtc;
    // protokół zapamiętany z poprzedniego udanego połączenia – próbowany jako pierwszy
    property PreferredProtocol: string read FPreferredProtocol write FPreferredProtocol;
    // protokół, na którym udało się połączyć ('6' = CAN 11 bit 500 kb/s itd.)
    property Protocol: string read FProtocol;
    property AdapterInfo: string read FAdapterInfo;
    // pojemność silnika [cm³] – potrzebna, gdy auto nie ma przepływomierza (spalanie z MAP)
    property EngineCc: Integer read FEngineCc write FEngineCc;
    // mnożnik spalania liczonego z czujników (1,0 = bez korekty)
    property FuelFactor: Double read FFuelFactor write FFuelFactor;
    property FuelMethod: TFuelMethod read FFuelMethod;
    // True, gdy widać zakładkę Diagnoza – wtedy odpytujemy też parametry diagnostyczne
    property DiagMode: Boolean read FDiagMode write FDiagMode;
    property OnStatus: TObdStatusEvent read FOnStatus write FOnStatus;
    property OnData: TObdDataEvent read FOnData write FOnData;
    property OnDtc: TObdDtcEvent read FOnDtc write FOnDtc;
    property OnInfo: TObdInfoEvent read FOnInfo write FOnInfo;
  end;

{ Funkcje publiczne – przydatne też do testów bez auta }
function HexToBytes(const S: string): TBytes;
function FindResponse(const AResp, AHeader: string; out AData: string): Boolean;
function DecodeDtc(const AHex4: string): string;
function ParseDtcResponse(const AResp: string; AIsCan: Boolean; const AHeader: string): TArray<string>;
function DtcDescription(const ACode: string): string;
function ProtocolName(const AProto: string): string;
// dekoduje odpowiedź trybu 01 do pola rekordu; False = nieznany PID lub za mało danych
function ApplyPid(var V: TObdValues; APid: Byte; const B: TBytes): Boolean;
function DecodeReadiness(const B: TBytes): TObdReadiness;
function ParseVin(const AResp: string): string;
function PidName(APid: Byte): string;
function FuelSystemText(AStatus: Integer): string;
// masa powietrza [g/s] z ciśnienia w kolektorze (metoda „speed-density”)
function SpeedDensityMafGs(AMapKpa, AIntakeC, ARpm, AEngineCc: Double; AVe: Double = 0.8): Double;
function FuelLphFromMaf(AMafGs: Double): Double;
// hamowanie silnikiem: obroty powyżej jałowych, noga z gazu – sterownik odcina wtrysk
function IsOverrun(ARpm, ASpeedKmh, AThrottlePct, AThrottleMinPct: Double): Boolean;

implementation

{ TObdValues }

procedure TObdValues.Clear;
begin
  Rpm := NaN; SpeedKmh := NaN; CoolantC := NaN; IntakeC := NaN;
  LoadPct := NaN; ThrottlePct := NaN; FuelLevelPct := NaN; MafGs := NaN;
  Voltage := NaN; OdometerKm := NaN; FuelLph := NaN; FuelL100 := NaN;
  OilC := NaN; AmbientC := NaN; MapKpa := NaN; BaroKpa := NaN; TimingDeg := NaN;
  StftPct := NaN; LtftPct := NaN; FuelSystem := -1; O2Volt1 := NaN; O2Volt2 := NaN;
  CatTempC := NaN; EcuVolt := NaN; RunTimeS := NaN; DistMilKm := NaN; DistClearKm := NaN;
  WarmupsClear := NaN;
end;

{ TObdReadiness }

function TObdReadiness.Incomplete: Integer;
var
  M: TObdMonitor;
begin
  Result := 0;
  for M in Monitors do
    if not M.Complete then
      Inc(Result);
end;

{ Parsowanie odpowiedzi }

function IsHexStr(const S: string): Boolean;
var
  C: Char;
begin
  Result := S <> '';
  for C in S do
    if not CharInSet(C, ['0'..'9', 'A'..'F']) then
      Exit(False);
end;

function HexToBytes(const S: string): TBytes;
var
  I, N: Integer;
begin
  N := Length(S) div 2;
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I] := StrToIntDef('$' + Copy(S, I * 2 + 1, 2), 0);
end;

function CleanLine(const S: string): string;
begin
  Result := UpperCase(Trim(S)).Replace(' ', '');
end;

function FindResponse(const AResp, AHeader: string; out AData: string): Boolean;
var
  Line, L: string;
begin
  AData := '';
  for Line in AResp.Split([#13]) do
  begin
    L := CleanLine(Line);
    // linie wieloramkowe CAN mają prefiks "0:", "1:" ...
    if (Length(L) > 2) and (L[2] = ':') then
      L := Copy(L, 3, MaxInt);
    if L.StartsWith(AHeader) and IsHexStr(L) then
    begin
      AData := Copy(L, Length(AHeader) + 1, MaxInt);
      Exit(True);
    end;
  end;
  Result := False;
end;

function DecodeDtc(const AHex4: string): string;
const
  Letters: array[0..3] of Char = ('P', 'C', 'B', 'U');
var
  N: Integer;
begin
  N := StrToIntDef('$' + Copy(AHex4, 1, 1), 0);
  Result := Letters[N shr 2] + IntToStr(N and 3) + Copy(AHex4, 2, 3);
end;

function ParseDtcResponse(const AResp: string; AIsCan: Boolean; const AHeader: string): TArray<string>;
var
  Messages: TArray<string>;
  Current, L, Data, Group: string;
  Line: string;
  InMulti: Boolean;
  Count, I: Integer;

  procedure Flush;
  begin
    if Current <> '' then
      Messages := Messages + [Current];
    Current := '';
  end;

begin
  Result := nil;
  Messages := nil;
  Current := '';
  InMulti := False;
  // 1. Zbierz komunikaty (jednoramkowe linie albo sklejone ramki CAN)
  for Line in AResp.Split([#13]) do
  begin
    L := CleanLine(Line);
    if L = '' then
      Continue;
    if (Length(L) = 3) and IsHexStr(L) then
    begin // nagłówek długości komunikatu wieloramkowego
      Flush;
      InMulti := True;
      Continue;
    end;
    if InMulti and (Length(L) > 2) and (L[2] = ':') then
    begin
      Current := Current + Copy(L, 3, MaxInt);
      Continue;
    end;
    Flush;
    InMulti := False;
    if IsHexStr(L) then
      Messages := Messages + [L];
  end;
  Flush;

  // 2. Dekoduj kody z każdego komunikatu
  for Data in Messages do
  begin
    if not Data.StartsWith(AHeader) then
      Continue;
    L := Copy(Data, Length(AHeader) + 1, MaxInt);
    if AIsCan then
    begin
      Count := StrToIntDef('$' + Copy(L, 1, 2), 0);
      L := Copy(L, 3, MaxInt);
    end
    else
      Count := MaxInt;
    I := 1;
    while (I + 3 <= Length(L)) and (Count > 0) do
    begin
      Group := Copy(L, I, 4);
      if Group <> '0000' then
      begin
        Result := Result + [DecodeDtc(Group)];
        Dec(Count);
      end
      else if AIsCan then
        Dec(Count);
      Inc(I, 4);
    end;
  end;
end;

type
  TDtcInfo = record
    Code: string;
    Desc: string;
  end;

const
  DtcTable: array[0..47] of TDtcInfo = (
    (Code: 'P0016'; Desc: 'Korelacja położenia wału korbowego i wałka rozrządu'),
    (Code: 'P0087'; Desc: 'Za niskie ciśnienie paliwa w listwie'),
    (Code: 'P0088'; Desc: 'Za wysokie ciśnienie paliwa w listwie'),
    (Code: 'P0100'; Desc: 'Czujnik przepływu powietrza (MAF) – usterka obwodu'),
    (Code: 'P0101'; Desc: 'Czujnik MAF – sygnał poza zakresem'),
    (Code: 'P0102'; Desc: 'Czujnik MAF – za niskie napięcie'),
    (Code: 'P0103'; Desc: 'Czujnik MAF – za wysokie napięcie'),
    (Code: 'P0106'; Desc: 'Czujnik ciśnienia w kolektorze (MAP) – sygnał poza zakresem'),
    (Code: 'P0110'; Desc: 'Czujnik temperatury powietrza dolotowego – usterka'),
    (Code: 'P0115'; Desc: 'Czujnik temperatury płynu chłodzącego – usterka'),
    (Code: 'P0117'; Desc: 'Czujnik temperatury płynu – za niskie napięcie'),
    (Code: 'P0118'; Desc: 'Czujnik temperatury płynu – za wysokie napięcie'),
    (Code: 'P0120'; Desc: 'Czujnik położenia przepustnicy – usterka'),
    (Code: 'P0128'; Desc: 'Płyn chłodzący nie osiąga temperatury (termostat)'),
    (Code: 'P0130'; Desc: 'Sonda lambda (bank 1, czujnik 1) – usterka obwodu'),
    (Code: 'P0133'; Desc: 'Sonda lambda (bank 1, czujnik 1) – wolna reakcja'),
    (Code: 'P0135'; Desc: 'Sonda lambda (bank 1, czujnik 1) – grzałka'),
    (Code: 'P0141'; Desc: 'Sonda lambda (bank 1, czujnik 2) – grzałka'),
    (Code: 'P0171'; Desc: 'Mieszanka zbyt uboga (bank 1)'),
    (Code: 'P0172'; Desc: 'Mieszanka zbyt bogata (bank 1)'),
    (Code: 'P0174'; Desc: 'Mieszanka zbyt uboga (bank 2)'),
    (Code: 'P0175'; Desc: 'Mieszanka zbyt bogata (bank 2)'),
    (Code: 'P0200'; Desc: 'Obwód wtryskiwaczy – usterka'),
    (Code: 'P0234'; Desc: 'Nadmierne ciśnienie doładowania'),
    (Code: 'P0299'; Desc: 'Za niskie ciśnienie doładowania'),
    (Code: 'P0300'; Desc: 'Losowe wypadanie zapłonów'),
    (Code: 'P0335'; Desc: 'Czujnik położenia wału korbowego – usterka'),
    (Code: 'P0340'; Desc: 'Czujnik położenia wałka rozrządu – usterka'),
    (Code: 'P0380'; Desc: 'Świece żarowe – usterka obwodu'),
    (Code: 'P0400'; Desc: 'Recyrkulacja spalin (EGR) – usterka przepływu'),
    (Code: 'P0401'; Desc: 'EGR – za mały przepływ'),
    (Code: 'P0402'; Desc: 'EGR – za duży przepływ'),
    (Code: 'P0420'; Desc: 'Sprawność katalizatora poniżej progu (bank 1)'),
    (Code: 'P0430'; Desc: 'Sprawność katalizatora poniżej progu (bank 2)'),
    (Code: 'P0440'; Desc: 'Układ odparowania paliwa (EVAP) – usterka'),
    (Code: 'P0442'; Desc: 'EVAP – mała nieszczelność'),
    (Code: 'P0455'; Desc: 'EVAP – duża nieszczelność (sprawdź korek wlewu)'),
    (Code: 'P0500'; Desc: 'Czujnik prędkości pojazdu – usterka'),
    (Code: 'P0505'; Desc: 'Układ regulacji biegu jałowego – usterka'),
    (Code: 'P0562'; Desc: 'Za niskie napięcie instalacji'),
    (Code: 'P0563'; Desc: 'Za wysokie napięcie instalacji'),
    (Code: 'P0700'; Desc: 'Usterka sterownika skrzyni biegów (szczegóły w TCU)'),
    (Code: 'P2002'; Desc: 'Filtr cząstek stałych (DPF) – sprawność poniżej progu'),
    (Code: 'P2463'; Desc: 'Filtr DPF – nadmierne nagromadzenie sadzy'),
    (Code: 'P0010'; Desc: 'Zmienne fazy rozrządu (bank 1) – usterka obwodu'),
    (Code: 'P0011'; Desc: 'Zmienne fazy rozrządu (bank 1) – zbyt wczesne ustawienie'),
    (Code: 'P0068'; Desc: 'Niezgodność MAP/MAF z położeniem przepustnicy'),
    (Code: 'P0113'; Desc: 'Czujnik temperatury powietrza – za wysokie napięcie')
  );

function DtcDescription(const ACode: string): string;
var
  Info: TDtcInfo;
  Base: string;
  Cyl: Integer;
begin
  Base := Copy(ACode, 1, 5);
  if Base = '' then
    Exit('');
  for Info in DtcTable do
    if Info.Code = Base then
      Exit(Info.Desc);
  // P0301..P0308 – wypadanie zapłonu w konkretnym cylindrze
  if Base.StartsWith('P030') then
  begin
    Cyl := StrToIntDef(Copy(Base, 5, 1), 0);
    if Cyl in [1..8] then
      Exit('Wypadanie zapłonu – cylinder ' + IntToStr(Cyl));
  end;
  case Base[1] of
    'P':
      if Copy(Base, 2, 1) = '0' then
        Result := 'Kod ogólny układu napędowego – sprawdź opis w internecie'
      else
        Result := 'Kod specyficzny dla producenta';
    'C': Result := 'Podwozie (ABS, zawieszenie)';
    'B': Result := 'Nadwozie (poduszki, komfort)';
    'U': Result := 'Komunikacja między sterownikami (CAN)';
  else
    Result := '';
  end;
end;

{ TObdClient }

function ProtocolName(const AProto: string): string;
begin
  if AProto = '' then
    Exit('nieznany');
  case UpCase(AProto[1]) of
    '0': Result := 'automatyczny';
    '1': Result := 'SAE J1850 PWM';
    '2': Result := 'SAE J1850 VPW';
    '3': Result := 'ISO 9141-2';
    '4': Result := 'KWP2000 (wolna inicjalizacja)';
    '5': Result := 'KWP2000 (szybka inicjalizacja)';
    '6': Result := 'CAN 11 bit 500 kb/s';
    '7': Result := 'CAN 29 bit 500 kb/s';
    '8': Result := 'CAN 11 bit 250 kb/s';
    '9': Result := 'CAN 29 bit 250 kb/s';
    'A': Result := 'SAE J1939 CAN';
  else
    Result := 'protokół ' + AProto;
  end;
end;

function IsValidProtocol(const P: string): Boolean;
begin
  Result := (Length(P) = 1) and CharInSet(UpCase(P[1]), ['1'..'9', 'A'..'C']);
end;

function IsCanProtocol(const P: string): Boolean;
begin
  Result := (P <> '') and CharInSet(UpCase(P[1]), ['6'..'9', 'A'..'C']);
end;

{ Dekodowanie danych trybu 01 }

function ApplyPid(var V: TObdValues; APid: Byte; const B: TBytes): Boolean;
var
  N: Integer;
begin
  case APid of
    $0C, $10, $1F, $21, $31, $3C, $42, $5E: N := 2;
    $A6: N := 4;
  else
    N := 1;
  end;
  Result := Length(B) >= N;
  if not Result then
    Exit;
  case APid of
    $03: V.FuelSystem := B[0];
    $04: V.LoadPct := B[0] * 100 / 255;
    $05: V.CoolantC := B[0] - 40;
    $06: V.StftPct := (B[0] - 128) * 100 / 128;
    $07: V.LtftPct := (B[0] - 128) * 100 / 128;
    $0B: V.MapKpa := B[0];
    $0C: V.Rpm := (B[0] * 256 + B[1]) / 4;
    $0D: V.SpeedKmh := B[0];
    $0E: V.TimingDeg := B[0] / 2 - 64;
    $0F: V.IntakeC := B[0] - 40;
    $10: V.MafGs := (B[0] * 256 + B[1]) / 100;
    $11: V.ThrottlePct := B[0] * 100 / 255;
    $14: V.O2Volt1 := B[0] / 200;
    $15: V.O2Volt2 := B[0] / 200;
    $1F: V.RunTimeS := B[0] * 256 + B[1];
    $21: V.DistMilKm := B[0] * 256 + B[1];
    $2F: V.FuelLevelPct := B[0] * 100 / 255;
    $30: V.WarmupsClear := B[0];
    $31: V.DistClearKm := B[0] * 256 + B[1];
    $33: V.BaroKpa := B[0];
    $3C: V.CatTempC := (B[0] * 256 + B[1]) / 10 - 40;
    $42: V.EcuVolt := (B[0] * 256 + B[1]) / 1000;
    $46: V.AmbientC := B[0] - 40;
    $5C: V.OilC := B[0] - 40;
    $5E: V.FuelLph := (B[0] * 256 + B[1]) / 20;
    $A6: V.OdometerKm := ((Int64(B[0]) shl 24) or (Int64(B[1]) shl 16) or
      (Int64(B[2]) shl 8) or Int64(B[3])) / 10;
  else
    Result := False;
  end;
end;

function DecodeReadiness(const B: TBytes): TObdReadiness;
const
  CONT: array[0..2] of string = ('wypadanie zapłonów', 'układ paliwowy', 'podzespoły');
  SPARK: array[0..7] of string = ('katalizator', 'podgrzewany katalizator',
    'układ odparowania paliwa (EVAP)', 'wtórne powietrze', 'klimatyzacja', 'sondy lambda',
    'grzałki sond lambda', 'recyrkulacja spalin (EGR)');
  DIESEL: array[0..7] of string = ('katalizator NMHC', 'układ NOx / SCR', '', 'ciśnienie doładowania',
    '', 'czujniki spalin', 'filtr cząstek stałych (DPF)', 'recyrkulacja spalin (EGR)');
var
  R: TObdReadiness;
  I: Integer;
  Name: string;

  procedure Add(const AName: string; AComplete: Boolean);
  var
    M: TObdMonitor;
  begin
    M.Name := AName;
    M.Complete := AComplete;
    R.Monitors := R.Monitors + [M];
  end;

begin
  R := Default(TObdReadiness);
  if Length(B) >= 4 then
  begin
    R.Valid := True;
    R.MilOn := (B[0] and $80) <> 0;
    R.DtcCount := B[0] and $7F;
    R.Diesel := (B[1] and $08) <> 0;
    // bajt B: bity 0–2 – test obsługiwany, bity 4–6 – test niezakończony
    for I := 0 to 2 do
      if (B[1] and (1 shl I)) <> 0 then
        Add(CONT[I], (B[1] and (1 shl (I + 4))) = 0);
    // bajt C – test obsługiwany, bajt D – test niezakończony
    for I := 0 to 7 do
    begin
      if R.Diesel then
        Name := DIESEL[I]
      else
        Name := SPARK[I];
      if (Name <> '') and ((B[2] and (1 shl I)) <> 0) then
        Add(Name, (B[3] and (1 shl I)) = 0);
    end;
  end;
  Result := R;
end;

function ParseVin(const AResp: string): string;
var
  Line, L, Hex, S: string;
  B: TBytes;
  I: Integer;
  C: Char;
begin
  Hex := '';
  for Line in AResp.Split([#13]) do
  begin
    L := CleanLine(Line);
    if (Length(L) <= 3) or not IsHexStr(L.Replace(':', '')) then
      Continue; // puste, „SEARCHING...”, nagłówek długości komunikatu CAN
    if L[2] = ':' then
    begin
      // CAN: ramki „0:” „1:” „2:”; pierwsza zaczyna się od 49 02 + liczba elementów
      L := Copy(L, 3, MaxInt);
      if (Hex = '') and L.StartsWith('4902') then
        L := Copy(L, 7, MaxInt);
      Hex := Hex + L;
    end
    else if L.StartsWith('4902') then
      Hex := Hex + Copy(L, 7, MaxInt); // K-Line: 49 02 + numer ramki + 4 bajty
  end;
  B := HexToBytes(Hex);
  S := '';
  for I := 0 to High(B) do
  begin
    C := Char(B[I]);
    if CharInSet(C, ['0'..'9', 'A'..'Z']) then
      S := S + C;
  end;
  if Length(S) > 17 then
    S := Copy(S, Length(S) - 16, 17);
  if Length(S) = 17 then
    Result := S
  else
    Result := '';
end;

function PidName(APid: Byte): string;
begin
  case APid of
    $01: Result := 'kontrolka silnika i gotowość autotestów';
    $02: Result := 'kod błędu z zamrożonej ramki';
    $03: Result := 'stan układu paliwowego (pętla lambda)';
    $04: Result := 'obciążenie silnika';
    $05: Result := 'temperatura płynu chłodzącego';
    $06: Result := 'korekta paliwa krótkoterminowa (bank 1)';
    $07: Result := 'korekta paliwa długoterminowa (bank 1)';
    $08: Result := 'korekta paliwa krótkoterminowa (bank 2)';
    $09: Result := 'korekta paliwa długoterminowa (bank 2)';
    $0A: Result := 'ciśnienie paliwa';
    $0B: Result := 'ciśnienie w kolektorze ssącym (MAP)';
    $0C: Result := 'obroty silnika';
    $0D: Result := 'prędkość';
    $0E: Result := 'wyprzedzenie zapłonu';
    $0F: Result := 'temperatura powietrza dolotowego';
    $10: Result := 'przepływ powietrza (MAF)';
    $11: Result := 'położenie przepustnicy';
    $12: Result := 'wtórne powietrze';
    $13: Result := 'lista sond lambda';
    $14: Result := 'sonda lambda przed katalizatorem (bank 1)';
    $15: Result := 'sonda lambda za katalizatorem (bank 1)';
    $16, $17: Result := 'dodatkowa sonda lambda (bank 1)';
    $18: Result := 'sonda lambda przed katalizatorem (bank 2)';
    $19: Result := 'sonda lambda za katalizatorem (bank 2)';
    $1A, $1B: Result := 'dodatkowa sonda lambda (bank 2)';
    $1C: Result := 'norma OBD, którą spełnia auto';
    $1D: Result := 'lista sond lambda';
    $1E: Result := 'stan przystawki odbioru mocy';
    $1F: Result := 'czas od uruchomienia silnika';
    $21: Result := 'dystans z zapaloną kontrolką';
    $22, $23: Result := 'ciśnienie w listwie paliwowej';
    $24..$2B: Result := 'sonda lambda szerokopasmowa (napięcie)';
    $2C: Result := 'sterowanie zaworem EGR';
    $2D: Result := 'odchyłka zaworu EGR';
    $2E: Result := 'sterowanie odparowaniem paliwa (EVAP)';
    $2F: Result := 'poziom paliwa w baku';
    $30: Result := 'rozgrzania silnika od skasowania błędów';
    $31: Result := 'dystans od skasowania błędów';
    $32: Result := 'ciśnienie par paliwa (EVAP)';
    $33: Result := 'ciśnienie atmosferyczne';
    $34..$3B: Result := 'sonda lambda szerokopasmowa (prąd)';
    $3C: Result := 'temperatura katalizatora (bank 1)';
    $3D: Result := 'temperatura katalizatora (bank 2)';
    $3E, $3F: Result := 'temperatura za katalizatorem';
    $41: Result := 'stan autotestów w bieżącej jeździe';
    $42: Result := 'napięcie zasilania sterownika';
    $43: Result := 'obciążenie bezwzględne';
    $44: Result := 'zadany skład mieszanki (lambda)';
    $45: Result := 'względne położenie przepustnicy';
    $46: Result := 'temperatura otoczenia';
    $47, $48: Result := 'położenie przepustnicy (czujnik dodatkowy)';
    $49..$4B: Result := 'położenie pedału gazu';
    $4C: Result := 'zadane położenie przepustnicy';
    $4D: Result := 'czas jazdy z zapaloną kontrolką';
    $4E: Result := 'czas od skasowania błędów';
    $51: Result := 'rodzaj paliwa';
    $52: Result := 'udział etanolu w paliwie';
    $53, $54: Result := 'ciśnienie par paliwa (EVAP)';
    $55..$58: Result := 'korekta od sondy za katalizatorem';
    $59: Result := 'ciśnienie w listwie paliwowej';
    $5A: Result := 'względne położenie pedału gazu';
    $5B: Result := 'stan baterii hybrydy';
    $5C: Result := 'temperatura oleju';
    $5D: Result := 'kąt wtrysku paliwa';
    $5E: Result := 'zużycie paliwa';
    $5F: Result := 'norma emisji spalin';
    $61: Result := 'zadany moment obrotowy';
    $62: Result := 'rzeczywisty moment obrotowy';
    $63: Result := 'moment odniesienia silnika';
    $64: Result := 'moment obrotowy w punktach pracy';
    $66: Result := 'przepływ powietrza (MAF)';
    $67: Result := 'temperatura płynu chłodzącego (czujniki dodatkowe)';
    $68: Result := 'temperatura powietrza dolotowego (czujniki dodatkowe)';
    $6B: Result := 'temperatura spalin w układzie EGR';
    $6C: Result := 'sterowanie przepustnicą';
    $70: Result := 'sterowanie ciśnieniem doładowania';
    $71: Result := 'sterowanie turbiną o zmiennej geometrii';
    $73: Result := 'ciśnienie spalin';
    $74: Result := 'obroty turbosprężarki';
    $75, $76: Result := 'temperatura turbosprężarki';
    $77: Result := 'temperatura powietrza za intercoolerem';
    $78, $79: Result := 'temperatura spalin';
    $7A, $7B: Result := 'różnica ciśnień na filtrze DPF';
    $7C: Result := 'temperatura filtra DPF';
    $7F: Result := 'łączny czas pracy silnika';
    $A6: Result := 'przebieg (licznik)';
  else
    Result := 'parametr producenta';
  end;
end;

function FuelSystemText(AStatus: Integer): string;
begin
  case AStatus of
    1: Result := 'zimny';       // pętla otwarta – silnik się rozgrzewa
    2: Result := 'zamknięta';   // normalna praca, sterownik koryguje mieszankę wg sondy
    4: Result := 'otwarta';     // pełny gaz albo hamowanie silnikiem
    8: Result := 'awaria';      // pętla otwarta z powodu usterki
    16: Result := 'usterka';    // pętla zamknięta, ale z usterką czujnika
  else
    Result := '—';
  end;
end;

const
  AFR_PETROL = 14.7;        // stechiometryczny stosunek powietrza do benzyny
  PETROL_DENSITY_GL = 745;  // gęstość benzyny [g/l]
  R_AIR = 287.05;           // stała gazowa powietrza [J/(kg·K)]

function SpeedDensityMafGs(AMapKpa, AIntakeC, ARpm, AEngineCc: Double; AVe: Double): Double;
begin
  // Silnik czterosuwowy napełnia całą pojemność co 2 obroty wału:
  //   masa powietrza = p · V · VE / (R · T) · (obr/min / 120)
  // VE (sprawność napełniania) ok. 0,8 dla silnika wolnossącego przy jeździe częściowym gazem.
  if IsNan(AMapKpa) or IsNan(ARpm) or (AEngineCc <= 0) then
    Exit(NaN);
  if IsNan(AIntakeC) then
    AIntakeC := 25;
  Result := (AMapKpa * 1000) * (AEngineCc / 1E6) * AVe / (R_AIR * (AIntakeC + 273.15)) *
    (ARpm / 120) * 1000;
end;

function FuelLphFromMaf(AMafGs: Double): Double;
begin
  // benzyna (i LPG jako ekwiwalent benzyny); diesel pracuje na ubogiej mieszance – tu nie pasuje
  Result := AMafGs * 3600 / (AFR_PETROL * PETROL_DENSITY_GL);
end;

function IsOverrun(ARpm, ASpeedKmh, AThrottlePct, AThrottleMinPct: Double): Boolean;
begin
  Result := not IsNan(ARpm) and not IsNan(ASpeedKmh) and not IsNan(AThrottlePct) and
    not IsNan(AThrottleMinPct) and (ARpm >= 1500) and (ASpeedKmh >= 20) and
    (AThrottlePct <= AThrottleMinPct + 1.5);
end;

{ TOilEstimator }

const
  // stała czasowa nagrzewania oleju względem płynu: płyn dochodzi do 90 °C po ok. 8 min,
  // olej do 80 °C po ok. 15–20 min jazdy
  OIL_TAU_S = 400;

procedure TOilEstimator.Reset;
begin
  FTemp := NaN;
  FLastMs := 0;
end;

function TOilEstimator.Update(ACoolantC: Double; ANowMs: Cardinal): Double;
var
  Dt: Double;
begin
  if not IsNan(ACoolantC) then
  begin
    if IsNan(FTemp) then
      FTemp := ACoolantC // start: zakładamy, że olej ma temperaturę płynu
    else
    begin
      Dt := Cardinal(ANowMs - FLastMs) / 1000;
      // przerwa w danych (np. aplikacja w tle) – nie przeskakujemy od razu do temperatury płynu
      Dt := Min(Dt, 60);
      FTemp := FTemp + (ACoolantC - FTemp) * (1 - Exp(-Dt / OIL_TAU_S));
    end;
    FLastMs := ANowMs;
  end;
  Result := FTemp;
end;

constructor TObdClient.Create(const ADeviceName: string; AFuel: TFuelKind);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FDeviceName := ADeviceName;
  FFuel := AFuel;
  FFuelFactor := 1;
  FThrottleMin := NaN;
  FValues.Clear;
end;

procedure TObdClient.RequestReadDtc;
begin
  TInterlocked.Exchange(FPending, CMD_READ_DTC);
end;

procedure TObdClient.RequestClearDtc;
begin
  TInterlocked.Exchange(FPending, CMD_CLEAR_DTC);
end;

procedure TObdClient.PostStatus(AState: TObdState; const AMsg: string);
var
  H: TObdStatusEvent;
  S: TObdState;
  M: string;
  Me: TObject;
begin
  Me := Self;
  H := FOnStatus;
  S := AState;
  M := AMsg;
  if Assigned(H) then
    Queue(procedure begin H(Me, S, M); end);
end;

procedure TObdClient.PostData;
var
  H: TObdDataEvent;
  V: TObdValues;
  Me: TObject;
begin
  Me := Self;
  H := FOnData;
  V := FValues;
  if Assigned(H) then
    Queue(procedure begin H(Me, V); end);
end;

procedure TObdClient.PostInfo;
var
  H: TObdInfoEvent;
  I: TObdInfo;
  Me: TObject;
begin
  Me := Self;
  H := FOnInfo;
  I := FInfo;
  if Assigned(H) then
    Queue(procedure begin H(Me, I); end);
end;

procedure TObdClient.PostDtc(const ACodes: TArray<string>; const AInfo: string);
var
  H: TObdDtcEvent;
  C: TArray<string>;
  M: string;
  Me: TObject;
begin
  Me := Self;
  H := FOnDtc;
  C := ACodes;
  M := AInfo;
  if Assigned(H) then
    Queue(procedure begin H(Me, C, M); end);
end;

function TObdClient.Send(const ACmd: string; ATimeoutMs: Cardinal): string;
var
  Data: TBytes;
  Resp: string;
  T0: Cardinal;
begin
  FSocket.SendData(TEncoding.ASCII.GetBytes(ACmd + #13));
  Resp := '';
  T0 := TThread.GetTickCount;
  repeat
    Data := FSocket.ReceiveData(50);
    if Length(Data) > 0 then
      Resp := Resp + TEncoding.ASCII.GetString(Data);
  until (Pos('>', Resp) > 0) or Terminated or (TThread.GetTickCount - T0 > ATimeoutMs);
  Result := Trim(Resp.Replace('>', '').Replace(#10, ''));
end;

function TObdClient.OpenSocket: Boolean;
var
  Mgr: TBluetoothManager;
  List: TBluetoothDeviceList;
  Dev: TBluetoothDevice;
  I: Integer;
begin
  Result := False;
  Mgr := TBluetoothManager.Current;
  if (Mgr = nil) or (Mgr.ConnectionState <> TBluetoothConnectionState.Connected) then
  begin
    PostStatus(osError, 'Bluetooth jest wyłączony lub niedostępny');
    Exit;
  end;
  Dev := nil;
  List := Mgr.GetPairedDevices;
  if List <> nil then
    for I := 0 to List.Count - 1 do
      if SameText(List[I].DeviceName, FDeviceName) then
      begin
        Dev := List[I];
        Break;
      end;
  if Dev = nil then
  begin
    PostStatus(osError, 'Nie znaleziono sparowanego adaptera "' + FDeviceName +
      '". Sparuj go w ustawieniach Bluetooth telefonu (PIN zwykle 1234 lub 0000).');
    Exit;
  end;
  // Większość klonów ELM327 działa z połączeniem "insecure", część wymaga "secure".
  try
    FSocket := Dev.CreateClientSocket(StringToGUID(SPP_UUID), False);
    FSocket.Connect;
  except
    FreeAndNil(FSocket);
    FSocket := Dev.CreateClientSocket(StringToGUID(SPP_UUID), True);
    FSocket.Connect;
  end;
  Result := FSocket.Connected;
  if not Result then
    PostStatus(osError, 'Nie udało się połączyć z adapterem');
end;

procedure TObdClient.CloseSocket;
begin
  if FSocket = nil then
    Exit;
  try
    FSocket.Close;
  except
    // ignorujemy błędy przy zamykaniu
  end;
  FreeAndNil(FSocket);
end;

procedure TObdClient.MarkSupported(ABase: Integer; const B: TBytes);
var
  I: Integer;
begin
  for I := 0 to 31 do
    if (I div 8 < Length(B)) and ((B[I div 8] and ($80 shr (I mod 8))) <> 0) and
      (ABase + I + 1 <= High(FSupported)) then
      FSupported[ABase + I + 1] := True;
end;

function TObdClient.Query01(APid: Byte; out B: TBytes): Boolean;
var
  Data: string;
begin
  B := nil;
  if FindResponse(Send('01' + IntToHex(APid, 2)), '41' + IntToHex(APid, 2), Data) then
    B := HexToBytes(Data);
  Result := Length(B) > 0;
end;

function TObdClient.TryProtocol(const AProto: string; out AResp, AData: string): Boolean;
var
  Timeout: Cardinal;
begin
  // Pierwsze zapytanie po ustawieniu protokołu inicjuje magistralę.
  // K-Line (ISO 9141 / KWP) budzi się kilka sekund, CAN odpowiada od razu,
  // a automatyczne szukanie sprawdza po kolei wszystkie protokoły.
  if AProto = '0' then
    Timeout := 15000
  else if CharInSet(AProto[1], ['3', '4', '5']) then
    Timeout := 9000
  else
    Timeout := 4000;
  Send('ATSP' + AProto);
  AResp := Send('0100', Timeout);
  Result := FindResponse(AResp, '4100', AData);
end;

function TObdClient.ReadVoltage: Double;
var
  R: string;
begin
  // napięcie na pinie 16 gniazda OBD = napięcie akumulatora, np. "12.4V"
  R := Send('ATRV').ToUpper.Replace('V', '').Trim;
  if not TryStrToFloat(R, Result, TFormatSettings.Invariant) or (Result <= 0) or (Result > 40) then
    Result := NaN;
end;

function TObdClient.NoEcuMessage(const ALastResp: string): string;
var
  V: Double;
  VS: string;
begin
  Result := 'Auto nie odpowiada – sprawdzono wszystkie protokoły OBD.';
  V := ReadVoltage;
  if not IsNan(V) then
  begin
    VS := Format('%.1f', [V], TFormatSettings.Invariant).Replace('.', ',');
    if V >= 13.2 then
      // ładuje alternator = silnik pracuje, więc zapłon na pewno jest włączony
      Result := Result + sLineBreak + 'Napięcie ' + VS + ' V – silnik pracuje, a sterownik nie odpowiada. ' +
        'Sprawdź, czy wtyczka adaptera siedzi do końca w gnieździe. Jeśli tak – winny jest zwykle adapter: ' +
        'tanie klony „v2.1” często nie obsługują magistrali auta (pewny wybór: ELM327 v1.5 z układem PIC18F25K80).'
    else if V >= 11 then
      Result := Result + sLineBreak + 'Napięcie ' + VS + ' V – silnik nie pracuje. Przekręć kluczyk do pozycji ' +
        'zapłonu (zaświecą się kontrolki na zegarach) albo uruchom silnik i połącz ponownie.'
    else
      Result := Result + sLineBreak + 'Napięcie ' + VS + ' V – za niskie. Sprawdź, czy adapter dobrze siedzi ' +
        'w gnieździe OBD i czy akumulator nie jest rozładowany.';
  end
  else
    Result := Result + sLineBreak + 'Włącz zapłon albo uruchom silnik i połącz ponownie.';
  if FAdapterInfo <> '' then
    Result := Result + sLineBreak + 'Adapter: ' + FAdapterInfo + '.';
  if ALastResp <> '' then
    Result := Result + ' Odpowiedź: ' + ALastResp.Replace(#13, ' ');
end;

const
  // korekty paliwa, pętla lambda, zapłon, MAP, sondy, katalizator, napięcie sterownika,
  // ciśnienie atmosferyczne, czas pracy, dystanse i rozgrzania od skasowania błędów
  DIAG_PIDS: array[0..13] of Byte = ($06, $07, $03, $0E, $0B, $14, $15, $3C, $42, $33, $1F, $31, $21, $30);

function TObdClient.InitAdapter: Boolean;
const
  // kolejność wg popularności: CAN (auta od ok. 2008 r.), potem starsze K-Line i amerykańskie J1850
  ORDER: array[0..8] of string = ('6', '8', '7', '9', '3', '5', '4', '1', '2');
var
  R, Data, P, LastResp: string;
  Base, I, N: Integer;
  B: TBytes;
  Found: Boolean;
begin
  Result := False;
  FProtocol := '';
  Send('ATZ', 4000);   // reset
  Send('ATE0');        // bez echa
  Send('ATL0');        // bez znaków LF
  Send('ATS0');        // bez spacji
  Send('ATH0');        // bez nagłówków
  Send('ATAT1');       // adaptacyjne czasy oczekiwania
  FAdapterInfo := Trim(Send('ATI').Replace(#13, ' '));
  Found := False;
  LastResp := '';

  // 1. protokół, który zadziałał ostatnio – zwykle łączy się od razu
  if IsValidProtocol(FPreferredProtocol) then
  begin
    PostStatus(osConnecting, 'Łączenie z autem (' + ProtocolName(FPreferredProtocol) + ')...');
    Found := TryProtocol(FPreferredProtocol, R, Data);
    if Found then
      FProtocol := UpperCase(FPreferredProtocol);
  end;

  // 2. automatyczne szukanie przez adapter
  if not Found and not Terminated then
  begin
    PostStatus(osConnecting, 'Szukam protokołu OBD...');
    Found := TryProtocol('0', R, Data);
    LastResp := R;
    if Found then
    begin
      P := UpperCase(Trim(Send('ATDPN')));  // np. "A6" = automatycznie wybrany protokół 6
      if P.StartsWith('A') and (Length(P) > 1) then
        P := Copy(P, 2, MaxInt);
      if IsValidProtocol(P) then
        FProtocol := P;
    end;
  end;

  // 3. każdy protokół po kolei – automatyczne szukanie w tanich klonach ELM327 bywa zawodne
  N := 0;
  for I := 0 to High(ORDER) do
  begin
    if Found or Terminated then
      Break;
    P := ORDER[I];
    Inc(N);
    if SameText(P, FPreferredProtocol) then
      Continue; // już sprawdzony w kroku 1
    PostStatus(osConnecting, Format('Próbuję: %s (%d z %d)...', [ProtocolName(P), N, Length(ORDER)]));
    Found := TryProtocol(P, R, Data);
    if Found then
      FProtocol := P;
  end;
  if Terminated then
    Exit;
  if not Found then
  begin
    PostStatus(osError, NoEcuMessage(LastResp));
    Exit;
  end;

  FillChar(FSupported, SizeOf(FSupported), 0);
  MarkSupported(0, HexToBytes(Data));
  Base := 0;
  while (Base < $E0) and FSupported[Base + $20] do
  begin
    Inc(Base, $20);
    if Query01(Base, B) then
      MarkSupported(Base, B)
    else
      Break;
  end;
  FIsCan := IsCanProtocol(FProtocol);

  // źródło spalania: gotowa wartość ze sterownika > przepływomierz > ciśnienie w kolektorze
  if FSupported[$5E] then
    FFuelMethod := fmEcu
  else if FFuel = fkDiesel then
    FFuelMethod := fmNone
  else if FSupported[$10] then
    FFuelMethod := fmMaf
  else if FSupported[$0B] and FSupported[$0C] then
  begin
    if FEngineCc > 0 then
      FFuelMethod := fmMap
    else
      FFuelMethod := fmMapNoCc;
  end
  else
    FFuelMethod := fmNone;

  // parametry odpytywane po kolei, gdy widać zakładkę Diagnoza
  FDiagPids := nil;
  for I := 0 to High(DIAG_PIDS) do
    if FSupported[DIAG_PIDS[I]] and not ((DIAG_PIDS[I] = $0B) and (FFuelMethod = fmMap)) then
      FDiagPids := FDiagPids + [DIAG_PIDS[I]];
  FDiagIdx := 0;
  FThrottleMin := NaN;
  Result := True;
end;

procedure TObdClient.ReadReadiness;
var
  B: TBytes;
begin
  if FSupported[$01] and Query01($01, B) then
    FInfo.Readiness := DecodeReadiness(B);
end;

procedure TObdClient.ReadVehicleInfo;
var
  I: Integer;
begin
  FInfo.Protocol := FProtocol;
  FInfo.FuelMethod := FFuelMethod;
  FInfo.Supported := [];
  for I := 1 to High(FSupported) do
    if FSupported[I] and (I mod $20 <> 0) then // pomijamy PID-y 20, 40... (to tylko mapy obsługi)
      Include(FInfo.Supported, I);
  FInfo.Vin := ParseVin(Send('0902', 4000));
  ReadReadiness;
  PostInfo;
end;

procedure TObdClient.PollPid(APid: Byte);
var
  B: TBytes;
begin
  if FSupported[APid] and Query01(APid, B) then
    ApplyPid(FValues, APid, B);
end;

procedure TObdClient.PollCycle(ACycle: Integer);
var
  V: Double;
  I: Integer;
begin
  // Co cykl: obroty, prędkość, spalanie
  PollPid($0C);
  PollPid($0D);
  // Co 2 cykle: obciążenie i przepustnica (podpowiedź zmiany biegu, hamowanie silnikiem)
  if ACycle mod 2 = 0 then
  begin
    PollPid($04);
    PollPid($11);
    // „Noga z gazu”: pierwszy wzorzec bierzemy na biegu jałowym (postój), potem już tylko
    // mniejsze wartości. Dzięki temu stała jazda tuż po połączeniu nie zostanie wzięta
    // za hamowanie silnikiem.
    if not IsNan(FValues.ThrottlePct) and not IsNan(FValues.Rpm) and (FValues.Rpm > 400) then
    begin
      if IsNan(FThrottleMin) then
      begin
        if (FValues.Rpm < 1200) and not IsNan(FValues.SpeedKmh) and (FValues.SpeedKmh < 5) then
          FThrottleMin := FValues.ThrottlePct;
      end
      else if FValues.ThrottlePct < FThrottleMin then
        FThrottleMin := FValues.ThrottlePct;
    end;
  end;

  case FFuelMethod of
    fmEcu:
      PollPid($5E); // sterownik podaje spalanie wprost
    fmMaf, fmMap:
      begin
        if FFuelMethod = fmMaf then
          PollPid($10)
        else
        begin
          // brak przepływomierza: masę powietrza liczymy z ciśnienia w kolektorze
          PollPid($0B);
          if IsNan(FValues.IntakeC) then
            PollPid($0F);
          FValues.MafGs := SpeedDensityMafGs(FValues.MapKpa, FValues.IntakeC, FValues.Rpm, FEngineCc);
        end;
        if IsOverrun(FValues.Rpm, FValues.SpeedKmh, FValues.ThrottlePct, FThrottleMin) then
          FValues.FuelLph := 0
        else if not IsNan(FValues.MafGs) then
          FValues.FuelLph := FuelLphFromMaf(FValues.MafGs) * FFuelFactor;
      end;
  end;
  if not IsNan(FValues.FuelLph) and not IsNan(FValues.SpeedKmh) and (FValues.SpeedKmh > 3) then
    FValues.FuelL100 := FValues.FuelLph / FValues.SpeedKmh * 100
  else
    FValues.FuelL100 := NaN;

  // Co 4 cykle: temperatury, paliwo, napięcie
  if ACycle mod 4 = 0 then
  begin
    PollPid($05);
    PollPid($0F);
    PollPid($2F);
    PollPid($5C);
    V := ReadVoltage;
    if not IsNan(V) then
      FValues.Voltage := V;
  end;

  // Co 20 cykli: przebieg i temperatura otoczenia (tylko jeśli auto je udostępnia)
  if ACycle mod 20 = 0 then
  begin
    PollPid($A6);
    PollPid($46);
  end;

  // Zakładka Diagnoza: po 3 dodatkowe parametry na cykl, żeby obroty i prędkość
  // nadal odświeżały się szybko (rozpoznawanie biegu)
  if FDiagMode and (Length(FDiagPids) > 0) then
    for I := 1 to Min(3, Length(FDiagPids)) do
    begin
      PollPid(FDiagPids[FDiagIdx mod Length(FDiagPids)]);
      Inc(FDiagIdx);
    end;
end;

procedure TObdClient.ReadDtc;
var
  Codes, Pending: TArray<string>;
  S: string;
begin
  Codes := ParseDtcResponse(Send('03', 6000), FIsCan, '43');
  Pending := ParseDtcResponse(Send('07', 6000), FIsCan, '47');
  for S in Pending do
    Codes := Codes + [S + ' (oczekujący)'];
  if Length(Codes) = 0 then
    PostDtc(Codes, 'Brak zapisanych błędów')
  else
    PostDtc(Codes, 'Znalezione błędy: ' + IntToStr(Length(Codes)));
  ReadReadiness;
  PostInfo;
end;

procedure TObdClient.ClearDtc;
var
  R, Data: string;
begin
  R := Send('04', 6000);
  if FindResponse(R, '44', Data) then
    PostDtc(nil, 'Błędy skasowane. Kontrolka zgaśnie, jeśli usterka nie wróci.')
  else
    PostDtc(nil, 'Nie udało się skasować błędów (silnik musi być wyłączony, zapłon włączony). Odpowiedź: ' +
      R.Replace(#13, ' '));
  // skasowanie zeruje też autotesty i liczniki dystansu
  ReadReadiness;
  PostInfo;
end;

procedure TObdClient.Execute;
var
  Cycle, Cmd: Integer;
begin
  try
    try
      PostStatus(osConnecting, 'Łączenie z ' + FDeviceName + '...');
      if not OpenSocket or Terminated then
        Exit;
      PostStatus(osConnecting, 'Inicjalizacja ELM327...');
      if not InitAdapter or Terminated then
        Exit;
      PostStatus(osConnected, 'Połączono – ' + ProtocolName(FProtocol));
      ReadVehicleInfo;  // VIN, lista obsługiwanych danych, gotowość autotestów
      Cycle := 0;
      while not Terminated do
      begin
        Cmd := TInterlocked.Exchange(FPending, 0);
        case Cmd of
          CMD_READ_DTC: ReadDtc;
          CMD_CLEAR_DTC: ClearDtc;
        else
          // autotesty kończą się podczas jazdy – odświeżamy je co jakiś czas na zakładce Diagnoza
          if FDiagMode and (Cycle mod 60 = 30) then
          begin
            ReadReadiness;
            PostInfo;
          end;
        end;
        PollCycle(Cycle);
        Inc(Cycle);
        PostData;
        if not FSocket.Connected then
          raise Exception.Create('Utracono połączenie z adapterem');
      end;
      PostStatus(osDisconnected, 'Rozłączono');
    except
      on E: Exception do
        PostStatus(osError, 'Błąd OBD: ' + E.Message);
    end;
  finally
    CloseSocket;
  end;
end;

end.
