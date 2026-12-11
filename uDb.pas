unit uDb;

{ Lokalna baza SQLite (FireDAC): ustawienia, przejazdy (ewidencja), koszty. }

interface

uses
  System.SysUtils, System.Classes, System.Variants, Data.DB,
  FireDAC.Stan.Intf, FireDAC.Stan.Option, FireDAC.Stan.Error, FireDAC.UI.Intf,
  FireDAC.Phys.Intf, FireDAC.Stan.Def, FireDAC.Stan.Pool, FireDAC.Stan.Async,
  FireDAC.Phys, FireDAC.Phys.SQLite, FireDAC.Phys.SQLiteDef, FireDAC.Stan.ExprFuncs,
  // Silnik SQLite wkompilowany w aplikację. Bez tego na Androidzie FireDAC szuka
  // systemowego libsqlite.so, którego od Androida 7 aplikacje nie mogą ładować
  // (błąd [FireDAC][Phys][SQLite]-314). Komponent położony na formularzu dodaje
  // ten moduł sam – my tworzymy połączenie w kodzie, więc trzeba go wpisać ręcznie.
  FireDAC.Phys.SQLiteWrapper.Stat,
  FireDAC.Stan.Param, FireDAC.DatS, FireDAC.DApt.Intf, FireDAC.DApt,
  FireDAC.Comp.Client, FireDAC.Comp.DataSet, FireDAC.Comp.UI, FireDAC.FMXUI.Wait;

const
  CAT_FUEL = 'Paliwo';
  ExpenseCategories: array[0..6] of string = (
    CAT_FUEL, 'Serwis / naprawa', 'Ubezpieczenie', 'Przegląd', 'Myjnia / kosmetyka',
    'Parking / opłaty', 'Inne');

type
  TTrip = record
    Id: Integer;
    Nr: Integer;           // kolejny numer wpisu w ewidencji
    StartTime: TDateTime;
    EndTime: TDateTime;
    StartOdo: Integer;
    EndOdo: Integer;
    DistanceKm: Double;    // dystans z GPS (dokładny)
    Purpose: string;       // cel wyjazdu
    Route: string;         // opis trasy (skąd – dokąd)
    Driver: string;
    function Km: Integer;  // km wg licznika (do ewidencji)
  end;

  TExpense = record
    Id: Integer;
    ExpDate: TDateTime;
    Category: string;
    Amount: Double;
    Liters: Double;
    Odometer: Integer;
    FullTank: Boolean;
    Note: string;
  end;

  TGarazDb = class
  private
    FConn: TFDConnection;
    function NewQuery: TFDQuery;
    procedure CreateSchema;
    function ScalarInt(const ASQL: string; const AParams: array of Variant; ADefault: Integer): Integer;
    function ScalarFloat(const ASQL: string; const AParams: array of Variant): Double;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    // ustawienia
    function GetSetting(const AKey: string; const ADefault: string = ''): string;
    procedure SetSetting(const AKey, AValue: string);
    // przejazdy
    procedure SaveTrip(var ATrip: TTrip);
    procedure DeleteTrip(AId: Integer);
    procedure UpdateTripRoute(AId: Integer; const ARoute: string);
    function GetTrip(AId: Integer; out ATrip: TTrip): Boolean;
    function GetTrips(AFrom, ATo: TDateTime): TArray<TTrip>;
    function LastOdometer: Integer;
    function OdometerBefore(ADate: TDateTime): Integer;
    function TripKm(AFrom, ATo: TDateTime): Integer;
    // koszty
    procedure SaveExpense(var AExp: TExpense);
    procedure DeleteExpense(AId: Integer);
    function GetExpenses(AFrom, ATo: TDateTime): TArray<TExpense>;
    function SumExpenses(AFrom, ATo: TDateTime): Double;
    function AvgConsumption(out ALper100: Double): Boolean;
  end;

implementation

{ TTrip }

function TTrip.Km: Integer;
begin
  Result := EndOdo - StartOdo;
end;

{ TGarazDb }

constructor TGarazDb.Create(const AFileName: string);
begin
  inherited Create;
  FConn := TFDConnection.Create(nil);
  FConn.LoginPrompt := False;
  FConn.ResourceOptions.SilentMode := True;
  FConn.Params.Clear;
  FConn.Params.Add('DriverID=SQLite');
  FConn.Params.Add('Database=' + AFileName);
  FConn.Params.Add('OpenMode=CreateUTF8');
  FConn.Params.Add('LockingMode=Normal');
  FConn.Connected := True;
  CreateSchema;
end;

destructor TGarazDb.Destroy;
begin
  FConn.Free;
  inherited;
end;

procedure TGarazDb.CreateSchema;
begin
  FConn.ExecSQL('CREATE TABLE IF NOT EXISTS settings (name TEXT PRIMARY KEY, val TEXT)');
  FConn.ExecSQL('CREATE TABLE IF NOT EXISTS trips (' +
    'id INTEGER PRIMARY KEY AUTOINCREMENT, start_time DATETIME NOT NULL, end_time DATETIME, ' +
    'start_odo INTEGER, end_odo INTEGER, distance_km REAL, purpose TEXT, route TEXT, driver TEXT)');
  FConn.ExecSQL('CREATE INDEX IF NOT EXISTS ix_trips_start ON trips(start_time)');
  FConn.ExecSQL('CREATE TABLE IF NOT EXISTS expenses (' +
    'id INTEGER PRIMARY KEY AUTOINCREMENT, exp_date DATETIME NOT NULL, category TEXT, ' +
    'amount REAL, liters REAL, odometer INTEGER, full_tank INTEGER, note TEXT)');
  FConn.ExecSQL('CREATE INDEX IF NOT EXISTS ix_exp_date ON expenses(exp_date)');
end;

function TGarazDb.NewQuery: TFDQuery;
begin
  Result := TFDQuery.Create(nil);
  Result.Connection := FConn;
end;

function TGarazDb.ScalarInt(const ASQL: string; const AParams: array of Variant; ADefault: Integer): Integer;
var
  V: Variant;
begin
  V := FConn.ExecSQLScalar(ASQL, AParams);
  if VarIsNull(V) or VarIsEmpty(V) then
    Result := ADefault
  else
    Result := V;
end;

function TGarazDb.ScalarFloat(const ASQL: string; const AParams: array of Variant): Double;
var
  V: Variant;
begin
  V := FConn.ExecSQLScalar(ASQL, AParams);
  if VarIsNull(V) or VarIsEmpty(V) then
    Result := 0
  else
    Result := V;
end;

function TGarazDb.GetSetting(const AKey, ADefault: string): string;
var
  V: Variant;
begin
  V := FConn.ExecSQLScalar('SELECT val FROM settings WHERE name = :n', [AKey]);
  if VarIsNull(V) or VarIsEmpty(V) then
    Result := ADefault
  else
    Result := VarToStr(V);
end;

procedure TGarazDb.SetSetting(const AKey, AValue: string);
begin
  FConn.ExecSQL('INSERT OR REPLACE INTO settings (name, val) VALUES (:n, :v)', [AKey, AValue]);
end;

{ --- przejazdy --- }

procedure TGarazDb.SaveTrip(var ATrip: TTrip);
begin
  if ATrip.Id = 0 then
  begin
    FConn.ExecSQL('INSERT INTO trips (start_time, end_time, start_odo, end_odo, distance_km, purpose, route, driver) ' +
      'VALUES (:a, :b, :c, :d, :e, :f, :g, :h)',
      [ATrip.StartTime, ATrip.EndTime, ATrip.StartOdo, ATrip.EndOdo, ATrip.DistanceKm,
       ATrip.Purpose, ATrip.Route, ATrip.Driver]);
    ATrip.Id := ScalarInt('SELECT last_insert_rowid()', [], 0);
  end
  else
    FConn.ExecSQL('UPDATE trips SET start_time = :a, end_time = :b, start_odo = :c, end_odo = :d, ' +
      'distance_km = :e, purpose = :f, route = :g, driver = :h WHERE id = :i',
      [ATrip.StartTime, ATrip.EndTime, ATrip.StartOdo, ATrip.EndOdo, ATrip.DistanceKm,
       ATrip.Purpose, ATrip.Route, ATrip.Driver, ATrip.Id]);
end;

procedure TGarazDb.DeleteTrip(AId: Integer);
begin
  FConn.ExecSQL('DELETE FROM trips WHERE id = :i', [AId]);
end;

procedure TGarazDb.UpdateTripRoute(AId: Integer; const ARoute: string);
begin
  FConn.ExecSQL('UPDATE trips SET route = :r WHERE id = :i', [ARoute, AId]);
end;

function ReadTrip(Q: TFDQuery): TTrip;
begin
  Result.Id := Q.FieldByName('id').AsInteger;
  Result.Nr := Q.FieldByName('nr').AsInteger;
  Result.StartTime := Q.FieldByName('start_time').AsDateTime;
  Result.EndTime := Q.FieldByName('end_time').AsDateTime;
  Result.StartOdo := Q.FieldByName('start_odo').AsInteger;
  Result.EndOdo := Q.FieldByName('end_odo').AsInteger;
  Result.DistanceKm := Q.FieldByName('distance_km').AsFloat;
  Result.Purpose := Q.FieldByName('purpose').AsString;
  Result.Route := Q.FieldByName('route').AsString;
  Result.Driver := Q.FieldByName('driver').AsString;
end;

const
  TRIP_SELECT =
    'SELECT t.id, t.start_time, t.end_time, t.start_odo, t.end_odo, t.distance_km, ' +
    't.purpose, t.route, t.driver, ' +
    '(SELECT COUNT(*) FROM trips t2 WHERE t2.start_time < t.start_time OR ' +
    '(t2.start_time = t.start_time AND t2.id <= t.id)) AS nr FROM trips t ';

function TGarazDb.GetTrip(AId: Integer; out ATrip: TTrip): Boolean;
var
  Q: TFDQuery;
begin
  Q := NewQuery;
  try
    Q.Open(TRIP_SELECT + 'WHERE t.id = :i', [AId]);
    Result := not Q.IsEmpty;
    if Result then
      ATrip := ReadTrip(Q);
  finally
    Q.Free;
  end;
end;

function TGarazDb.GetTrips(AFrom, ATo: TDateTime): TArray<TTrip>;
var
  Q: TFDQuery;
begin
  Result := nil;
  Q := NewQuery;
  try
    Q.Open(TRIP_SELECT + 'WHERE t.start_time >= :a AND t.start_time < :b ORDER BY t.start_time, t.id',
      [AFrom, ATo]);
    while not Q.Eof do
    begin
      Result := Result + [ReadTrip(Q)];
      Q.Next;
    end;
  finally
    Q.Free;
  end;
end;

function TGarazDb.LastOdometer: Integer;
begin
  Result := ScalarInt('SELECT end_odo FROM trips ORDER BY start_time DESC, id DESC LIMIT 1', [],
    StrToIntDef(GetSetting('odo_start', '0'), 0));
end;

function TGarazDb.OdometerBefore(ADate: TDateTime): Integer;
begin
  Result := ScalarInt('SELECT end_odo FROM trips WHERE start_time < :a ORDER BY start_time DESC, id DESC LIMIT 1',
    [ADate], StrToIntDef(GetSetting('odo_start', '0'), 0));
end;

function TGarazDb.TripKm(AFrom, ATo: TDateTime): Integer;
begin
  Result := ScalarInt('SELECT SUM(end_odo - start_odo) FROM trips WHERE start_time >= :a AND start_time < :b',
    [AFrom, ATo], 0);
end;

{ --- koszty --- }

procedure TGarazDb.SaveExpense(var AExp: TExpense);
begin
  if AExp.Id = 0 then
  begin
    FConn.ExecSQL('INSERT INTO expenses (exp_date, category, amount, liters, odometer, full_tank, note) ' +
      'VALUES (:a, :b, :c, :d, :e, :f, :g)',
      [AExp.ExpDate, AExp.Category, AExp.Amount, AExp.Liters, AExp.Odometer, Ord(AExp.FullTank), AExp.Note]);
    AExp.Id := ScalarInt('SELECT last_insert_rowid()', [], 0);
  end
  else
    FConn.ExecSQL('UPDATE expenses SET exp_date = :a, category = :b, amount = :c, liters = :d, ' +
      'odometer = :e, full_tank = :f, note = :g WHERE id = :i',
      [AExp.ExpDate, AExp.Category, AExp.Amount, AExp.Liters, AExp.Odometer, Ord(AExp.FullTank),
       AExp.Note, AExp.Id]);
end;

procedure TGarazDb.DeleteExpense(AId: Integer);
begin
  FConn.ExecSQL('DELETE FROM expenses WHERE id = :i', [AId]);
end;

function TGarazDb.GetExpenses(AFrom, ATo: TDateTime): TArray<TExpense>;
var
  Q: TFDQuery;
  E: TExpense;
begin
  Result := nil;
  Q := NewQuery;
  try
    Q.Open('SELECT * FROM expenses WHERE exp_date >= :a AND exp_date < :b ORDER BY exp_date DESC, id DESC',
      [AFrom, ATo]);
    while not Q.Eof do
    begin
      E.Id := Q.FieldByName('id').AsInteger;
      E.ExpDate := Q.FieldByName('exp_date').AsDateTime;
      E.Category := Q.FieldByName('category').AsString;
      E.Amount := Q.FieldByName('amount').AsFloat;
      E.Liters := Q.FieldByName('liters').AsFloat;
      E.Odometer := Q.FieldByName('odometer').AsInteger;
      E.FullTank := Q.FieldByName('full_tank').AsInteger <> 0;
      E.Note := Q.FieldByName('note').AsString;
      Result := Result + [E];
      Q.Next;
    end;
  finally
    Q.Free;
  end;
end;

function TGarazDb.SumExpenses(AFrom, ATo: TDateTime): Double;
begin
  Result := ScalarFloat('SELECT SUM(amount) FROM expenses WHERE exp_date >= :a AND exp_date < :b', [AFrom, ATo]);
end;

function TGarazDb.AvgConsumption(out ALper100: Double): Boolean;
// Metoda "do pełna": litry zatankowane po pierwszym pełnym baku aż do ostatniego
// pełnego baku, podzielone przez kilometry przejechane między tymi tankowaniami.
var
  Q: TFDQuery;
  Liters: TArray<Double>;
  Odo: TArray<Integer>;
  Full: TArray<Boolean>;
  I, F0, F1: Integer;
  SumL: Double;
begin
  Result := False;
  ALper100 := 0;
  Q := NewQuery;
  try
    Q.Open('SELECT liters, odometer, full_tank FROM expenses WHERE category = :c AND odometer > 0 ' +
      'AND liters > 0 ORDER BY odometer', [CAT_FUEL]);
    while not Q.Eof do
    begin
      Liters := Liters + [Q.Fields[0].AsFloat];
      Odo := Odo + [Q.Fields[1].AsInteger];
      Full := Full + [Q.Fields[2].AsInteger <> 0];
      Q.Next;
    end;
  finally
    Q.Free;
  end;
  F0 := -1;
  F1 := -1;
  for I := 0 to High(Full) do
    if Full[I] then
    begin
      if F0 < 0 then
        F0 := I
      else
        F1 := I;
    end;
  if (F0 < 0) or (F1 < 0) or (Odo[F1] <= Odo[F0]) then
    Exit;
  SumL := 0;
  for I := F0 + 1 to F1 do
    SumL := SumL + Liters[I];
  ALper100 := SumL / (Odo[F1] - Odo[F0]) * 100;
  Result := True;
end;

end.
