unit uGear;

{ Rozpoznawanie biegu na podstawie obrotów i prędkości z OBD.

  Na danym biegu stosunek R = obroty / prędkość (obr/min na 1 km/h) jest stały,
  bo zależy tylko od przełożenia skrzyni, przekładni głównej i obwodu koła.
  Typowo: 1. bieg ~120, 2. ~70, 3. ~45, 4. ~35, 5. ~28.

  Przełożeń nie trzeba znać – klasa uczy się ich sama podczas jazdy:
  stabilne odczyty R trafiają do histogramu (w skali logarytmicznej), a jego
  wyraźne szczyty to kolejne biegi. Numeracja idzie od najwyższego biegu
  (najmniejsze R), bo najwyższe biegi pojawiają się najszybciej; 1. bieg przy
  prędkości powyżej 12 km/h trwa krótko i może zostać nauczony jako ostatni.

  Odczyty niestabilne (zmiana biegu, wciśnięte sprzęgło, poślizg) są odrzucane,
  bo R zmienia się wtedy z odczytu na odczyt. }

interface

uses
  System.SysUtils, System.Math, System.Classes, System.Generics.Collections;

type
  TShiftHint = (shNone, shUp, shDown);

  TGearEstimator = class
  private const
    LN_MIN = 2.0;         // ln(R) dla pierwszego koszyka (R ≈ 7,4)
    BIN_W = 0.02;         // szerokość koszyka ≈ 2%
    BINS = 180;           // zakres do R ≈ 270
    PEAK_SEP = 6;         // minimalny odstęp szczytów: 6 koszyków ≈ 12,7%
    MATCH_TOL = 0.07;     // tolerancja dopasowania biegu ≈ 7%
    STABLE_TOL = 0.03;    // odczyty uznane za stabilne: rozrzut < 3%
    MIN_LEARN_KMH = 12;   // przy małej prędkości odczyt km/h jest za mało dokładny
    MIN_LEARN_RPM = 1000; // pomijamy bieg jałowy (luz, sprzęgło)
  private
    FHist: array[0..BINS - 1] of Integer;
    FGearCount: Integer;
    FRatios: TArray<Double>;  // znalezione przełożenia, malejąco (od najniższego znalezionego biegu)
    FRecent: array[0..2] of Double;
    FRecentCount: Integer;
    FSamples: Integer;
    FSinceRecompute: Integer;
    FMissingLow: Integer;
    FReady: Boolean;
    procedure Analyze;
    procedure SetGearCount(AValue: Integer);
    function BinOf(ALnR: Double): Integer;
    function GetReady: Boolean;
    function GetFoundGears: Integer;
    function GetMissingLow: Integer;
  public
    constructor Create(AGearCount: Integer);
    procedure Reset;
    procedure Recompute;
    // uczenie – wywołuj dla każdego odczytu z OBD; zwraca True, jeśli próbka została przyjęta
    function AddSample(ARpm, ASpeedKmh: Double): Boolean;
    // 0 = nie wiadomo (luz, sprzęgło, jeszcze się uczy)
    function Detect(ARpm, ASpeedKmh: Double): Integer;
    function SaveToString: string;
    procedure LoadFromString(const S: string);
    function RatiosText: string;
    property GearCount: Integer read FGearCount write SetGearCount;
    property Ratios: TArray<Double> read FRatios;
    // gotowy, gdy zna wszystkie biegi albo wszystkie poza 1.
    property Ready: Boolean read GetReady;
    property FoundGears: Integer read GetFoundGears;
    // ile najniższych biegów brakuje wśród znalezionych (numeracja = indeks + 1 + MissingLow)
    property MissingLow: Integer read GetMissingLow;
    property Samples: Integer read FSamples;
  end;

  // Wygładzanie wskazania: nowy bieg pokazujemy dopiero, gdy wyjdzie dwa razy
  // z rzędu – inaczej podczas zmiany biegu na ułamek sekundy migałby inny.
  TGearFilter = record
  private
    FShown, FLast: Integer;
  public
    procedure Reset;
    function Update(ARawGear: Integer): Integer;
    property Shown: Integer read FShown;
  end;

// Podpowiedź zmiany biegu (jazda ekonomiczna). ADiesel – niższe progi obrotów.
function ShiftHint(AGear, AGearCount: Integer; ARpm, AThrottlePct, ALoadPct: Double;
  ADiesel: Boolean): TShiftHint;

implementation

{ TGearEstimator }

constructor TGearEstimator.Create(AGearCount: Integer);
begin
  inherited Create;
  Reset;
  SetGearCount(AGearCount);
end;

procedure TGearEstimator.SetGearCount(AValue: Integer);
begin
  FGearCount := EnsureRange(AValue, 3, 10);
  Recompute;
end;

procedure TGearEstimator.Reset;
begin
  FillChar(FHist, SizeOf(FHist), 0);
  FRatios := nil;
  FRecentCount := 0;
  FSamples := 0;
  FSinceRecompute := 0;
  FMissingLow := FGearCount;
  FReady := False;
end;

function TGearEstimator.BinOf(ALnR: Double): Integer;
begin
  Result := Floor((ALnR - LN_MIN) / BIN_W);
end;

function TGearEstimator.GetFoundGears: Integer;
begin
  Result := Length(FRatios);
end;

function TGearEstimator.GetMissingLow: Integer;
begin
  Result := FMissingLow;
end;

function TGearEstimator.GetReady: Boolean;
begin
  Result := FReady;
end;

procedure TGearEstimator.Analyze;
const
  FIRST_STEP = 1.62; // skok 1.→2. bieg zwykle 1,7–1,9; między wyższymi 1,15–1,55
  MAX_STEP = 2.2;    // większy skok = między znalezionymi brakuje biegu
var
  N, I: Integer;
  Steps: TArray<Double>;
  AllSmall, FirstIsFirst: Boolean;
begin
  // Ustala, które biegi znamy. Brakować może 1. biegu (powyżej 12 km/h trwa
  // krótko) albo najwyższych (sama jazda po mieście). Gdy nie da się tego
  // rozstrzygnąć, lepiej nie podawać biegu niż podać zły.
  FReady := False;
  N := Length(FRatios);
  FMissingLow := FGearCount - N;
  if N < 2 then
    Exit;
  SetLength(Steps, N - 1);
  for I := 0 to N - 2 do
  begin
    Steps[I] := FRatios[I] / FRatios[I + 1];
    if Steps[I] > MAX_STEP then
      Exit;
  end;
  if FMissingLow = 0 then
  begin
    FReady := True;
    Exit;
  end;
  // W prawdziwej skrzyni skoki maleją ku wyższym biegom (np. 1,8 / 1,5 / 1,33 / 1,24).
  // Skok wyraźnie większy od poprzedniego oznacza pominięty bieg między szczytami.
  for I := 1 to High(Steps) do
    if Steps[I] > Steps[I - 1] + 0.08 then
      Exit;
  AllSmall := True;
  for I := 0 to High(Steps) do
    if Steps[I] >= FIRST_STEP then
      AllSmall := False;
  // 1. bieg jest wśród znalezionych: duży pierwszy skok (1.→2.), a po nim
  // typowy skok 2.→3. (1,35–1,6). Np. 2./4./5. bieg dają skoki 2,0 i 1,22 – to nie 1./2./3.
  FirstIsFirst := (N >= 3) and (FGearCount <= 6) and (Steps[0] >= FIRST_STEP) and
    (Steps[1] >= 1.35) and (Steps[1] < FIRST_STEP);
  for I := 2 to High(Steps) do
    if Steps[I] >= FIRST_STEP then
      FirstIsFirst := False;
  if FirstIsFirst then
  begin
    FMissingLow := 0; // brakuje najwyższych biegów
    FReady := True;
  end
  else if (FMissingLow = 1) and AllSmall then
    FReady := True;   // brakuje tylko 1. biegu
end;

function TGearEstimator.AddSample(ARpm, ASpeedKmh: Double): Boolean;
var
  R, Mean, MinR, MaxR: Double;
  I, B: Integer;
begin
  Result := False;
  if IsNan(ARpm) or IsNan(ASpeedKmh) or (ASpeedKmh < MIN_LEARN_KMH) or (ARpm < MIN_LEARN_RPM) then
  begin
    FRecentCount := 0;
    Exit;
  end;
  R := ARpm / ASpeedKmh;
  // okno 3 ostatnich odczytów
  FRecent[0] := FRecent[1];
  FRecent[1] := FRecent[2];
  FRecent[2] := R;
  if FRecentCount < 3 then
    Inc(FRecentCount);
  if FRecentCount < 3 then
    Exit;
  MinR := Min(FRecent[0], Min(FRecent[1], FRecent[2]));
  MaxR := Max(FRecent[0], Max(FRecent[1], FRecent[2]));
  Mean := (FRecent[0] + FRecent[1] + FRecent[2]) / 3;
  // ECU podaje prędkość w pełnych km/h – przy małej prędkości samo zaokrąglenie
  // daje kilka procent rozrzutu, więc tolerancja rośnie, gdy prędkość maleje
  if (MaxR - MinR) / Mean > STABLE_TOL + 0.6 / ASpeedKmh then
    Exit;
  B := BinOf(Ln(Mean));
  if (B < 0) or (B >= BINS) then
    Exit;
  Inc(FHist[B]);
  Inc(FSamples);
  Inc(FSinceRecompute);
  Result := True;
  // przeliczamy co jakiś czas (częściej na początku nauki)
  if (FSinceRecompute >= 25) or (not Ready and (FSinceRecompute >= 5)) then
    Recompute;
  // ochrona przed przepełnieniem przy bardzo długiej nauce
  if FHist[B] > 1000000 then
    for I := 0 to BINS - 1 do
      FHist[I] := FHist[I] div 2;
end;

procedure TGearEstimator.Recompute;
type
  TPeak = record
    Bin: Integer;
    Score: Integer;
  end;
var
  Smooth: array[0..BINS - 1] of Integer;
  Peaks, Chosen: TArray<TPeak>;
  P: TPeak;
  I, J, MinScore, Total, W, SumW: Integer;
  Taken: Boolean;
  Center, Tmp: Double;
begin
  FSinceRecompute := 0;
  Total := 0;
  for I := 0 to BINS - 1 do
  begin
    Smooth[I] := FHist[I];
    if I > 0 then
      Inc(Smooth[I], FHist[I - 1]);
    if I < BINS - 1 then
      Inc(Smooth[I], FHist[I + 1]);
    Inc(Total, FHist[I]);
  end;
  // szczyt musi mieć co najmniej 8 próbek i 0,4% wszystkich – odrzuca przypadkowe odczyty,
  // a jednocześnie nie gubi 1. biegu po długiej jeździe trasą
  MinScore := Max(8, Round(Total * 0.004));

  // lokalne maksima
  Peaks := nil;
  for I := 0 to BINS - 1 do
    if (Smooth[I] >= MinScore) and ((I = 0) or (Smooth[I] >= Smooth[I - 1])) and
      ((I = BINS - 1) or (Smooth[I] > Smooth[I + 1])) then
    begin
      P.Bin := I;
      P.Score := Smooth[I];
      Peaks := Peaks + [P];
    end;

  // od najsilniejszych: bierzemy szczyt, jeśli nie leży za blisko już wybranego
  for I := 0 to High(Peaks) - 1 do
    for J := I + 1 to High(Peaks) do
      if Peaks[J].Score > Peaks[I].Score then
      begin
        P := Peaks[I];
        Peaks[I] := Peaks[J];
        Peaks[J] := P;
      end;
  Chosen := nil;
  for P in Peaks do
  begin
    if Length(Chosen) >= FGearCount then
      Break;
    Taken := False;
    for J := 0 to High(Chosen) do
      if Abs(Chosen[J].Bin - P.Bin) < PEAK_SEP then
        Taken := True;
    if not Taken then
      Chosen := Chosen + [P];
  end;

  // środek szczytu = średnia ważona z sąsiednich koszyków, potem R = exp(ln R)
  FRatios := nil;
  for P in Chosen do
  begin
    SumW := 0;
    Center := 0;
    for J := Max(0, P.Bin - 2) to Min(BINS - 1, P.Bin + 2) do
    begin
      W := FHist[J];
      Inc(SumW, W);
      Center := Center + W * (J + 0.5);
    end;
    if SumW > 0 then
      Center := Center / SumW
    else
      Center := P.Bin + 0.5;
    FRatios := FRatios + [Exp(LN_MIN + Center * BIN_W)];
  end;
  // malejąco: najpierw najniższy bieg (największe R)
  TArray.Sort<Double>(FRatios);
  for I := 0 to (Length(FRatios) div 2) - 1 do
  begin
    Tmp := FRatios[I];
    FRatios[I] := FRatios[High(FRatios) - I];
    FRatios[High(FRatios) - I] := Tmp;
  end;
  Analyze;
end;

function TGearEstimator.Detect(ARpm, ASpeedKmh: Double): Integer;
var
  LnR, Best: Double;
  I: Integer;
begin
  Result := 0;
  if not Ready or IsNan(ARpm) or IsNan(ASpeedKmh) or (ASpeedKmh < 5) or (ARpm < 400) then
    Exit;
  LnR := Ln(ARpm / ASpeedKmh);
  Best := MATCH_TOL;
  for I := 0 to High(FRatios) do
    if Abs(LnR - Ln(FRatios[I])) < Best then
    begin
      Best := Abs(LnR - Ln(FRatios[I]));
      Result := I + 1 + GetMissingLow;
    end;
  // 1. bieg jeszcze nienauczony: wyraźnie krótszy od najniższego znanego to właśnie on
  if (Result = 0) and (GetMissingLow = 1) and (LnR > Ln(FRatios[0]) + 0.25) and (LnR < Ln(FRatios[0]) + 0.9) then
    Result := 1;
end;

function TGearEstimator.SaveToString: string;
var
  SB: TStringBuilder;
  I: Integer;
begin
  // zapis rzadki: "koszyk:liczba;koszyk:liczba;..."
  SB := TStringBuilder.Create;
  try
    for I := 0 to BINS - 1 do
      if FHist[I] > 0 then
      begin
        if SB.Length > 0 then
          SB.Append(';');
        SB.Append(I).Append(':').Append(FHist[I]);
      end;
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

procedure TGearEstimator.LoadFromString(const S: string);
var
  Part: string;
  Kv: TArray<string>;
  B, N: Integer;
begin
  Reset;
  for Part in S.Split([';']) do
  begin
    Kv := Part.Split([':']);
    if Length(Kv) <> 2 then
      Continue;
    B := StrToIntDef(Kv[0], -1);
    N := StrToIntDef(Kv[1], 0);
    if (B >= 0) and (B < BINS) and (N > 0) then
    begin
      FHist[B] := N;
      Inc(FSamples, N);
    end;
  end;
  Recompute;
end;

function TGearEstimator.RatiosText: string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(FRatios) do
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + Format('%d: %.0f', [I + 1 + Max(0, GetMissingLow), FRatios[I]]);
  end;
end;

{ TGearFilter }

procedure TGearFilter.Reset;
begin
  FShown := 0;
  FLast := 0;
end;

function TGearFilter.Update(ARawGear: Integer): Integer;
begin
  if ARawGear = FLast then
    FShown := ARawGear;
  FLast := ARawGear;
  Result := FShown;
end;

function ShiftHint(AGear, AGearCount: Integer; ARpm, AThrottlePct, ALoadPct: Double;
  ADiesel: Boolean): TShiftHint;
var
  UpRpm, DownRpm: Double;
begin
  Result := shNone;
  if (AGear <= 0) or IsNan(ARpm) then
    Exit;
  if ADiesel then
  begin
    UpRpm := 2300;
    DownRpm := 1200;
  end
  else
  begin
    UpRpm := 2800;
    DownRpm := 1300;
  end;
  // wyżej: wysokie obroty bez mocnego przyspieszania (przy gazie w podłogę obroty są celowe)
  if (ARpm > UpRpm) and (AGear < AGearCount) and (IsNan(AThrottlePct) or (AThrottlePct < 60)) then
    Result := shUp
  // niżej: silnik „męczy się” – niskie obroty przy dużym obciążeniu
  else if (ARpm < DownRpm) and (AGear > 1) and not IsNan(ALoadPct) and (ALoadPct > 70) then
    Result := shDown;
end;

end.
