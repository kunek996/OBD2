unit uMain;

{ Formularz główny „Garaż OBD”.
  Interfejs budowany jest w kodzie (BuildUI), dzięki czemu plik .fmx jest
  minimalny, a całą logikę widać w jednym miejscu.

  Zakładki:
    Trasa      – rejestrowanie przejazdu z GPS (kilometrówka)
    OBD        – „Na żywo”: dane z ELM327, bieg, olej, spalanie;
                 „Diagnoza”: błędy, gotowość do przeglądu, korekty paliwa, VIN
    Ewidencja  – lista przejazdów z miesiąca, edycja, eksport CSV/HTML
    Koszty     – tankowania i wydatki, średnie spalanie, koszt 1 km
    Opcje      – dane pojazdu, kierowca, adapter OBD, przypomnienia }

interface

uses
  System.SysUtils, System.Types, System.UITypes, System.Classes, System.Math, System.DateUtils,
  System.IOUtils, System.Sensors, System.Sensors.Components, System.Permissions, System.Bluetooth,
  FMX.Types, FMX.Controls, FMX.Forms, FMX.Graphics, FMX.Dialogs, FMX.DialogService,
  FMX.TabControl, FMX.Layouts, FMX.StdCtrls, FMX.Edit, FMX.ListBox, FMX.Objects,
  FMX.DateTimeCtrls, FMX.Platform, FMX.MediaLibrary, FMX.Controls.Presentation,
  FMX.BehaviorManager,
  uCommon, uDb, uObd, uReport, uGear;

type
  TTile = record
    Box: TRectangle;
    Caption: TLabel;
    Value: TLabel;
    Pid: Integer;   // PID trybu 01, z którego pochodzi wartość; -1 = zawsze dostępna
  end;

  // Etykieta wielowierszowa, która dopasowuje wysokość do tekstu także po zmianie
  // szerokości. Standardowe AutoSize w FMX liczy wysokość tylko przy zmianie tekstu,
  // więc tekst ustawiony na niewidocznej jeszcze zakładce zostawiał puste pasy.
  TWrapLabel = class(TLabel)
  private
    FLastWidth: Single;
    FFitting: Boolean;
  protected
    procedure Resize; override;
    procedure DoTextChanged; override;
  public
    procedure FitHeight;
  end;

  TFormMain = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
  private
    FDb: TGarazDb;
    FTabs: TTabControl;
    FTabTrip, FTabObd, FTabLog, FTabCosts, FTabSettings: TTabItem;
    FStackCounter: Integer;

    // --- Trasa ---
    FLblReminders: TLabel;
    FLblDistance, FLblTime, FLblSpeed, FLblGps: TLabel;
    FBtnTrip: TRectangle;
    FLblBtnTrip: TLabel;
    FEdStartOdo, FEdPurpose, FEdFrom, FEdTo: TEdit;

    // --- OBD ---
    FLblObdStatus: TLabel;
    FBtnObd: TButton;
    FObdTabs: TTabControl;
    FTabObdLive, FTabObdDiag: TTabItem;
    FTiles: array[0..11] of TTile;      // zakładka „Na żywo”
    FDiagTiles: array[0..13] of TTile;  // zakładka „Diagnoza”
    FLblDtc: TLabel;
    FLblFuelInfo, FLblOilInfo: TLabel;
    FLblCarInfo, FLblReadiness, FLblSupported: TLabel;
    FObdInfo: TObdInfo;
    FHasInfo: Boolean;
    FOilEst: TOilEstimator;

    // --- bieg ---
    FLblGear, FLblGearHint, FLblGearInfo: TLabel;
    FCbGears: TComboBox;
    FLblGearLearn: TLabel;
    FGear: TGearEstimator;
    FGearFilter: TGearFilter;
    FHintPending: TShiftHint;
    FHintCount: Integer;
    FGearUnsaved: Integer;

    // --- Ewidencja ---
    FMonth: TDateTime;
    FLblMonth, FLblLogSummary: TLabel;
    FListTrips: TListBox;

    // --- edytor przejazdu (nakładka) ---
    FTripEditor: TRectangle;
    FLblEditorTitle: TLabel;
    FDeTrip: TDateEdit;
    FEdTripPurpose, FEdTripRoute, FEdTripOdoStart, FEdTripOdoEnd, FEdTripDriver: TEdit;
    FEditTripId: Integer;

    // --- Koszty ---
    FDeExp: TDateEdit;
    FCbExpCat: TComboBox;
    FEdExpAmount, FEdExpLiters, FEdExpOdo, FEdExpNote: TEdit;
    FChkFull: TCheckBox;
    FLblExpSummary: TLabel;
    FExpRows: TLayout;

    // --- Opcje ---
    FEdPlate, FEdVehicle, FEdDriver, FEdOdoStart, FEdOilKm, FEdOcDate, FEdInspDate: TEdit;
    FDeEvStart: TDateEdit;
    FCbFuel, FCbAdapter: TComboBox;
    FEdEngineCc, FEdFuelCorr: TEdit;

    // --- stan ---
    FLocation: TLocationSensor;
    FTimer: TTimer;
    FTickCount: Integer;
    FObd: TObdClient;
    FObdValues: TObdValues;
    FTripActive: Boolean;
    FTripStart: TDateTime;
    FTripDistM: Double;
    FHasLast: Boolean;
    FLastCoord: TLocationCoord2D;
    FLastFix: TDateTime;
    FHasStartCoord: Boolean;
    FStartAfterPermission: Boolean;
    FStartupTimer: TTimer;
    FStartupError: string;
    FGeoTarget: Integer;   // 0 – brak, 1 – „Skąd” bieżącej trasy, 2 – „Dokąd” zapisanej trasy
    FGeoTripId: Integer;
    FGeoFrom: string;

    // budowa UI
    procedure BuildUI;
    procedure BuildTripTab;
    procedure BuildObdTab;
    procedure BuildLogTab;
    procedure BuildTripEditor;
    procedure BuildCostsTab;
    procedure BuildSettingsTab;
    function NewTab(const ACaption: string): TTabItem;
    function NewScroll(AParent: TFmxObject): TVertScrollBox;
    procedure Stack(C: TControl; AParent: TFmxObject; ATopMargin: Single = 4);
    function AddLabel(AParent: TFmxObject; const AText: string; ASize: Single = 14;
      ABold: Boolean = False; AColor: TAlphaColor = TAlphaColors.Black; AHeight: Single = 24): TLabel;
    function AddWrapLabel(AParent: TFmxObject; const AText: string; ASize: Single;
      ABold: Boolean; AColor: TAlphaColor): TLabel;
    function AddEdit(AParent: TFmxObject; const ACaption: string;
      AKeyboard: TVirtualKeyboardType = TVirtualKeyboardType.Default; const APrompt: string = ''): TEdit;
    function AddDate(AParent: TFmxObject; const ACaption: string): TDateEdit;
    function AddCombo(AParent: TFmxObject; const ACaption: string; const AItems: array of string): TComboBox;
    function AddButton(AParent: TFmxObject; const AText: string; AOnClick: TNotifyEvent): TButton;
    function AddButtonRow(AParent: TFmxObject; const ACaptions: array of string;
      const AHandlers: array of TNotifyEvent; AAlign: TAlignLayout = TAlignLayout.Top): TGridLayout;
    procedure ButtonRowResize(Sender: TObject);
    procedure TileGridResize(Sender: TObject);
    function NewTileGrid(AParent: TFmxObject; ACount: Integer): TGridLayout;
    function NewTile(AGrid: TGridLayout; const ACaption: string; APid: Integer): TTile;

    // ogólne
    procedure ShowMsg(const AMsg: string);
    procedure Confirm(const AMsg: string; const AOnYes: TProc);
    procedure FormKeyUp(Sender: TObject; var Key: Word; var KeyChar: Char; Shift: TShiftState);
    procedure StartupTick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
    function AppEvent(AAppEvent: TApplicationEvent; AContext: TObject): Boolean;
    procedure KeepScreenOn(AOn: Boolean);
    procedure RefreshAll;
    procedure RefreshReminders;

    // trasa / GPS
    procedure RequestLocationPermission;
    procedure PermissionsResult(Sender: TObject; const APermissions: TArray<string>;
      const AGrantResults: TArray<TPermissionStatus>);
    procedure TripButtonClick(Sender: TObject);
    procedure StartTrip;
    procedure StopTrip;
    procedure FinishTrip(ASave: Boolean);
    procedure UpdateTripUI;
    procedure LocationChanged(Sender: TObject; const OldLocation, NewLocation: TLocationCoord2D);
    procedure TimerTick(Sender: TObject);
    procedure SaveTripState;
    procedure RestoreTripState;
    procedure RequestGeocode(ATarget: Integer; const ACoord: TLocationCoord2D; ATripId: Integer);
    procedure GeocodeReverse(const Address: TCivicAddress);

    // OBD
    procedure ObdButtonClick(Sender: TObject);
    procedure DisconnectObd;
    procedure ObdStatus(Sender: TObject; AState: TObdState; const AMsg: string);
    procedure ObdData(Sender: TObject; const AValues: TObdValues);
    procedure ObdDtc(Sender: TObject; const ACodes: TArray<string>; const AInfo: string);
    procedure ObdTerminated(Sender: TObject);
    procedure ObdInfo(Sender: TObject; const AInfo: TObdInfo);
    procedure ObdTabsChange(Sender: TObject);
    procedure UpdateDiagMode;
    procedure ResetObdInfo;
    procedure UpdateInfoLabels;
    procedure SetTile(const T: TTile; const AText: string; AColor: TAlphaColor);
    procedure UpdateTiles;
    procedure UpdateDiagTiles;
    procedure UpdateGear;
    procedure UpdateGearLearnLabel;
    procedure SaveGearLearning;
    procedure ResetGearClick(Sender: TObject);
    procedure ReadDtcClick(Sender: TObject);
    procedure ClearDtcClick(Sender: TObject);

    // ewidencja
    procedure RefreshLog;
    procedure PrevMonthClick(Sender: TObject);
    procedure NextMonthClick(Sender: TObject);
    procedure TripItemClick(const Sender: TCustomListBox; const Item: TListBoxItem);
    procedure AddTripClick(Sender: TObject);
    procedure ExportClick(Sender: TObject);
    procedure OpenTripEditor(AId: Integer);
    procedure TripEditorSave(Sender: TObject);
    procedure TripEditorDelete(Sender: TObject);
    procedure TripEditorCancel(Sender: TObject);

    // koszty
    procedure RefreshExpenses;
    procedure SaveExpenseClick(Sender: TObject);
    procedure ExpenseRowClick(Sender: TObject);

    // opcje
    procedure LoadSettings;
    procedure SaveSettingsClick(Sender: TObject);
    procedure RefreshAdaptersClick(Sender: TObject);
    procedure RefreshAdapters(AShowErrors: Boolean);
  end;

var
  FormMain: TFormMain;

implementation

{$R *.fmx}

uses
  FMX.TextLayout,
{$IFDEF ANDROID}
  Androidapi.Helpers, Androidapi.JNI.App, Androidapi.JNI.GraphicsContentViewText, FMX.Helpers.Android,
{$ENDIF}
  System.StrUtils;

const
  PERM_FINE = 'android.permission.ACCESS_FINE_LOCATION';
  PERM_COARSE = 'android.permission.ACCESS_COARSE_LOCATION';

  COLOR_GREEN = TAlphaColor($FF2E7D32);
  COLOR_RED = TAlphaColor($FFC62828);
  COLOR_TILE = TAlphaColor($FFECEFF1);
  COLOR_WARN = TAlphaColor($FFFFCDD2);
  COLOR_GRAY = TAlphaColor($FF616161);
  COLOR_DARK = TAlphaColor($FF263238);
  COLOR_ORANGE = TAlphaColor($FFE65100);
  COLOR_BLUE = TAlphaColor($FF1565C0);
  COLOR_AMBER = TAlphaColor($FFFFE0B2);  // tło kafelka: wartość warta uwagi
  COLOR_COLD = TAlphaColor($FFBBDEFB);   // tło kafelka: olej jeszcze zimny
  OIL_WARM_C = 70;                       // poniżej – olej niedogrzany, bez wysokich obrotów

  TILE_HEIGHT = 84;

procedure StyleText(L: TLabel; ASize: Single; ABold: Boolean; AColor: TAlphaColor);
begin
  L.StyledSettings := L.StyledSettings - [TStyledSetting.Size, TStyledSetting.Style,
    TStyledSetting.FontColor, TStyledSetting.Other];
  L.TextSettings.Font.Size := ASize;
  if ABold then
    L.TextSettings.Font.Style := [TFontStyle.fsBold]
  else
    L.TextSettings.Font.Style := [];
  L.TextSettings.FontColor := AColor;
end;

{ TWrapLabel }

procedure TWrapLabel.FitHeight;
var
  Layout: TTextLayout;
  H: Single;
begin
  if FFitting or (Width < 20) then
    Exit; // jeszcze nieułożona – policzymy po pierwszej zmianie szerokości
  FFitting := True;
  try
    H := 4;
    if Text <> '' then
    begin
      Layout := TTextLayoutManager.DefaultTextLayout.Create;
      try
        Layout.BeginUpdate;
        try
          Layout.Font := ResultingTextSettings.Font;
          Layout.WordWrap := True;
          Layout.MaxSize := TPointF.Create(Width, 100000);
          Layout.Text := Text;
        finally
          Layout.EndUpdate;
        end;
        H := Ceil(Layout.TextHeight) + 6;
      finally
        Layout.Free;
      end;
    end;
    if Abs(Height - H) > 0.5 then
      Height := H;
  finally
    FFitting := False;
  end;
end;

procedure TWrapLabel.Resize;
begin
  inherited;
  if Abs(Width - FLastWidth) > 0.5 then
  begin
    FLastWidth := Width;
    FitHeight;
  end;
end;

procedure TWrapLabel.DoTextChanged;
begin
  inherited;
  FitHeight;
end;

function DataDir: string;
begin
{$IFDEF ANDROID}
  Result := System.IOUtils.TPath.GetDocumentsPath;  // prywatny katalog aplikacji
{$ELSE}
  Result := System.IOUtils.TPath.Combine(System.IOUtils.TPath.GetDocumentsPath, 'GarazOBD');
{$ENDIF}
  ForceDirectories(Result);
end;

function BuildRoute(const AFrom, ATo: string): string;
var
  F, T: string;
begin
  F := Trim(AFrom);
  T := Trim(ATo);
  if (F <> '') and (T <> '') then
    Result := F + ' – ' + T
  else
    Result := F + T;
end;

function TryParseDate(const S: string; out D: TDateTime): Boolean;
begin
  Result := TryStrToDate(Trim(S), D, FS);
end;

{ ====================================================================== }
{ Budowa interfejsu                                                      }
{ ====================================================================== }

procedure TFormMain.Stack(C: TControl; AParent: TFmxObject; ATopMargin: Single);
begin
  // Kontrolki z Align=Top układają się wg Position.Y – rosnący licznik
  // gwarantuje, że każda nowa kontrolka trafi na dół listy.
  Inc(FStackCounter);
  C.Parent := AParent;
  C.Position.Y := FStackCounter * 1000.0;
  C.Align := TAlignLayout.Top;
  C.Margins.Top := ATopMargin;
  C.Margins.Left := 10;
  C.Margins.Right := 10;
end;

function TFormMain.NewTab(const ACaption: string): TTabItem;
begin
  Result := TTabItem.Create(FTabs);
  Result.Parent := FTabs;
  Result.Text := ACaption;
end;

function TFormMain.NewScroll(AParent: TFmxObject): TVertScrollBox;
begin
  Result := TVertScrollBox.Create(Self);
  Result.Parent := AParent;
  Result.Align := TAlignLayout.Client;
end;

function TFormMain.AddLabel(AParent: TFmxObject; const AText: string; ASize: Single;
  ABold: Boolean; AColor: TAlphaColor; AHeight: Single): TLabel;
begin
  Result := TLabel.Create(Self);
  Stack(Result, AParent);
  Result.Height := AHeight;
  Result.WordWrap := True;
  Result.Text := AText;
  StyleText(Result, ASize, ABold, AColor);
end;

function TFormMain.AddWrapLabel(AParent: TFmxObject; const AText: string; ASize: Single;
  ABold: Boolean; AColor: TAlphaColor): TLabel;
var
  L: TWrapLabel;
begin
  L := TWrapLabel.Create(Self);
  Stack(L, AParent);
  L.Height := 24;
  L.WordWrap := True;
  L.TextSettings.VertAlign := TTextAlign.Leading;
  StyleText(L, ASize, ABold, AColor); // czcionka przed tekstem – wysokość liczona już właściwą czcionką
  L.Text := AText;
  L.FitHeight;
  Result := L;
end;

function TFormMain.AddEdit(AParent: TFmxObject; const ACaption: string;
  AKeyboard: TVirtualKeyboardType; const APrompt: string): TEdit;
begin
  AddLabel(AParent, ACaption, 12, False, COLOR_GRAY, 18).Margins.Top := 8;
  Result := TEdit.Create(Self);
  Stack(Result, AParent, 0);
  Result.Height := 38;
  Result.KeyboardType := AKeyboard;
  Result.TextPrompt := APrompt;
end;

function TFormMain.AddDate(AParent: TFmxObject; const ACaption: string): TDateEdit;
begin
  AddLabel(AParent, ACaption, 12, False, COLOR_GRAY, 18).Margins.Top := 8;
  Result := TDateEdit.Create(Self);
  Stack(Result, AParent, 0);
  Result.Height := 38;
  Result.Format := 'dd.mm.yyyy';
  Result.Date := Date;
end;

function TFormMain.AddCombo(AParent: TFmxObject; const ACaption: string;
  const AItems: array of string): TComboBox;
var
  S: string;
begin
  AddLabel(AParent, ACaption, 12, False, COLOR_GRAY, 18).Margins.Top := 8;
  Result := TComboBox.Create(Self);
  Stack(Result, AParent, 0);
  Result.Height := 38;
  for S in AItems do
    Result.Items.Add(S);
  if Result.Count > 0 then
    Result.ItemIndex := 0;
end;

function TFormMain.AddButton(AParent: TFmxObject; const AText: string; AOnClick: TNotifyEvent): TButton;
begin
  Result := TButton.Create(Self);
  Stack(Result, AParent, 8);
  Result.Height := 44;
  Result.Text := AText;
  Result.OnClick := AOnClick;
end;

function TFormMain.AddButtonRow(AParent: TFmxObject; const ACaptions: array of string;
  const AHandlers: array of TNotifyEvent; AAlign: TAlignLayout): TGridLayout;
var
  I: Integer;
  B: TButton;
begin
  Result := TGridLayout.Create(Self);
  // OnResize podpinamy przed wyrównaniem, żeby złapać pierwszą zmianę szerokości
  Result.Tag := Length(ACaptions);
  Result.OnResize := ButtonRowResize;
  Result.ItemHeight := 46;
  if AAlign = TAlignLayout.Top then
    Stack(Result, AParent, 8)
  else
  begin
    Result.Parent := AParent;
    Result.Align := AAlign;
    Result.Margins.Rect := RectF(6, 4, 6, 4);
  end;
  Result.Height := 46;
  ButtonRowResize(Result);
  for I := 0 to High(ACaptions) do
  begin
    B := TButton.Create(Self);
    B.Parent := Result;
    B.Text := ACaptions[I];
    B.OnClick := AHandlers[I];
    B.Margins.Rect := RectF(2, 2, 2, 2);
  end;
end;

procedure TFormMain.ButtonRowResize(Sender: TObject);
var
  G: TGridLayout;
begin
  G := Sender as TGridLayout;
  if G.Tag > 0 then
    G.ItemWidth := Max(10.0, Floor(G.Width / G.Tag));
end;

procedure TFormMain.TileGridResize(Sender: TObject);
var
  G: TGridLayout;
begin
  G := Sender as TGridLayout;
  G.ItemWidth := Max(10.0, Floor(G.Width / 2));
end;

function TFormMain.NewTileGrid(AParent: TFmxObject; ACount: Integer): TGridLayout;
begin
  Result := TGridLayout.Create(Self);
  Result.OnResize := TileGridResize;
  Result.ItemHeight := TILE_HEIGHT;
  Stack(Result, AParent, 8);
  Result.Height := TILE_HEIGHT * ((ACount + 1) div 2);
  TileGridResize(Result);
end;

function TFormMain.NewTile(AGrid: TGridLayout; const ACaption: string; APid: Integer): TTile;
var
  R: TRectangle;
  L1, L2: TLabel;
begin
  R := TRectangle.Create(Self);
  R.Parent := AGrid;
  R.Fill.Color := COLOR_TILE;
  R.Stroke.Kind := TBrushKind.None;
  R.XRadius := 8;
  R.YRadius := 8;
  R.Margins.Rect := RectF(3, 3, 3, 3);
  R.Padding.Rect := RectF(8, 4, 8, 4);
  L1 := TLabel.Create(Self);
  L1.Parent := R;
  L1.Align := TAlignLayout.Top;
  L1.Height := 18;
  L1.Text := ACaption;
  StyleText(L1, 12, False, COLOR_GRAY);
  L2 := TLabel.Create(Self);
  L2.Parent := R;
  L2.Align := TAlignLayout.Client;
  L2.Text := '—';
  StyleText(L2, 26, True, COLOR_DARK);
  L2.TextSettings.HorzAlign := TTextAlign.Center;
  Result.Box := R;
  Result.Caption := L1;
  Result.Value := L2;
  Result.Pid := APid;
end;

procedure TFormMain.BuildUI;
begin
  FTabs := TTabControl.Create(Self);
  FTabs.Parent := Self;
  FTabs.Align := TAlignLayout.Client;
  FTabs.FullSize := TBehaviorBoolean.True;
  FTabTrip := NewTab('Trasa');
  FTabObd := NewTab('OBD');
  FTabLog := NewTab('Ewidencja');
  FTabCosts := NewTab('Koszty');
  FTabSettings := NewTab('Opcje');
  BuildTripTab;
  BuildObdTab;
  BuildLogTab;
  BuildCostsTab;
  BuildSettingsTab;
  BuildTripEditor;
  FTabs.ActiveTab := FTabTrip;
end;

procedure TFormMain.BuildTripTab;
var
  S: TVertScrollBox;
begin
  S := NewScroll(FTabTrip);
  FLblReminders := AddLabel(S, '', 14, True, COLOR_ORANGE, 24);
  FLblReminders.Margins.Top := 8;
  FLblDistance := AddLabel(S, '0,0 km', 52, True, COLOR_DARK, 80);
  FLblDistance.TextSettings.HorzAlign := TTextAlign.Center;
  FLblTime := AddLabel(S, 'Czas jazdy: 00:00:00', 16, False, COLOR_DARK, 24);
  FLblTime.TextSettings.HorzAlign := TTextAlign.Center;
  FLblSpeed := AddLabel(S, 'Prędkość: — km/h', 16, False, COLOR_DARK, 24);
  FLblSpeed.TextSettings.HorzAlign := TTextAlign.Center;
  FLblGps := AddLabel(S, 'GPS: wyłączony', 12, False, COLOR_GRAY, 20);
  FLblGps.TextSettings.HorzAlign := TTextAlign.Center;

  FBtnTrip := TRectangle.Create(Self);
  Stack(FBtnTrip, S, 12);
  FBtnTrip.Height := 68;
  FBtnTrip.Fill.Color := COLOR_GREEN;
  FBtnTrip.Stroke.Kind := TBrushKind.None;
  FBtnTrip.XRadius := 12;
  FBtnTrip.YRadius := 12;
  FBtnTrip.HitTest := True;
  FBtnTrip.OnClick := TripButtonClick;
  FLblBtnTrip := TLabel.Create(Self);
  FLblBtnTrip.Parent := FBtnTrip;
  FLblBtnTrip.Align := TAlignLayout.Client;
  FLblBtnTrip.HitTest := False;
  StyleText(FLblBtnTrip, 20, True, TAlphaColors.White);
  FLblBtnTrip.TextSettings.HorzAlign := TTextAlign.Center;

  FEdStartOdo := AddEdit(S, 'Stan licznika na starcie (km)', TVirtualKeyboardType.NumberPad);
  FEdPurpose := AddEdit(S, 'Cel wyjazdu', TVirtualKeyboardType.Default, 'np. spotkanie z klientem, dostawa');
  FEdFrom := AddEdit(S, 'Skąd', TVirtualKeyboardType.Default, 'uzupełni się z GPS');
  FEdTo := AddEdit(S, 'Dokąd', TVirtualKeyboardType.Default, 'uzupełni się z GPS po zakończeniu');
  AddLabel(S, 'Podczas przejazdu ekran pozostaje włączony – zostaw telefon w uchwycie. ' +
    'Jeśli połączysz OBD, a auto podaje przebieg, licznik zostanie pobrany z ECU.',
    12, False, COLOR_GRAY, 52).Margins.Top := 12;
end;

procedure TFormMain.BuildObdTab;
var
  S: TVertScrollBox;
  G: TGridLayout;
  Box: TRectangle;
  Lay: TLayout;
  L: TLabel;
begin
  // status i przycisk nad podzakładkami – widoczne zarówno „Na żywo”, jak i w „Diagnozie”
  FLblObdStatus := AddWrapLabel(FTabObd, 'Nie połączono', 14, True, COLOR_DARK); // komunikat o błędzie bywa kilkuwierszowy
  FLblObdStatus.Margins.Top := 8;
  FBtnObd := AddButton(FTabObd, 'Połącz z OBD', ObdButtonClick);

  FObdTabs := TTabControl.Create(Self);
  FObdTabs.Parent := FTabObd;
  FObdTabs.Align := TAlignLayout.Client;
  FObdTabs.Margins.Top := 6;
  FObdTabs.TabPosition := TTabPosition.Top;
  FTabObdLive := TTabItem.Create(FObdTabs);
  FTabObdLive.Parent := FObdTabs;
  FTabObdLive.Text := 'Na żywo';
  FTabObdDiag := TTabItem.Create(FObdTabs);
  FTabObdDiag.Parent := FObdTabs;
  FTabObdDiag.Text := 'Diagnoza';
  FObdTabs.ActiveTab := FTabObdLive;
  FObdTabs.OnChange := ObdTabsChange;

  { ---------- Na żywo ---------- }
  S := NewScroll(FTabObdLive);

  // panel biegu: duża cyfra po lewej, podpowiedź i stan nauki po prawej
  Box := TRectangle.Create(Self);
  Stack(Box, S, 8);
  Box.Height := 112;
  Box.Fill.Color := COLOR_TILE;
  Box.Stroke.Kind := TBrushKind.None;
  Box.XRadius := 8;
  Box.YRadius := 8;
  Box.Margins.Left := 13;
  Box.Margins.Right := 13;
  Box.Padding.Rect := RectF(8, 4, 8, 4);
  Lay := TLayout.Create(Self);
  Lay.Parent := Box;
  Lay.Align := TAlignLayout.Left;
  Lay.Width := 96;
  L := TLabel.Create(Self);
  L.Parent := Lay;
  L.Align := TAlignLayout.Top;
  L.Height := 18;
  L.Text := 'Bieg';
  StyleText(L, 12, False, COLOR_GRAY);
  FLblGear := TLabel.Create(Self);
  FLblGear.Parent := Lay;
  FLblGear.Align := TAlignLayout.Client;
  FLblGear.Text := '—';
  StyleText(FLblGear, 60, True, COLOR_DARK);
  FLblGear.TextSettings.HorzAlign := TTextAlign.Center;
  // prawa kolumna we własnym kontenerze – inaczej Align=Top zająłby całą szerokość nad cyfrą
  Lay := TLayout.Create(Self);
  Lay.Parent := Box;
  Lay.Align := TAlignLayout.Client;
  Lay.Margins.Left := 8;
  FLblGearHint := TLabel.Create(Self);
  FLblGearHint.Parent := Lay;
  FLblGearHint.Align := TAlignLayout.Top;
  FLblGearHint.Height := 48;
  FLblGearHint.Margins.Top := 10;
  FLblGearHint.Text := '';
  StyleText(FLblGearHint, 20, True, COLOR_ORANGE);
  FLblGearInfo := TLabel.Create(Self);
  FLblGearInfo.Parent := Lay;
  FLblGearInfo.Align := TAlignLayout.Client;
  FLblGearInfo.WordWrap := True;
  FLblGearInfo.Text := 'Połącz OBD – bieg zostanie rozpoznany z obrotów i prędkości.';
  StyleText(FLblGearInfo, 12, False, COLOR_GRAY);

  G := NewTileGrid(S, Length(FTiles));
  FTiles[0] := NewTile(G, 'Obroty [obr/min]', $0C);
  FTiles[1] := NewTile(G, 'Prędkość [km/h]', $0D);
  FTiles[2] := NewTile(G, 'Płyn chłodzący [°C]', $05);
  FTiles[3] := NewTile(G, 'Olej [°C]', -1);
  FTiles[4] := NewTile(G, 'Powietrze dolot. [°C]', $0F);
  FTiles[5] := NewTile(G, 'Temp. zewnętrzna [°C]', $46);
  FTiles[6] := NewTile(G, 'Obciążenie [%]', $04);
  FTiles[7] := NewTile(G, 'Przepustnica [%]', $11);
  FTiles[8] := NewTile(G, 'Spalanie [l/100 km]', -1);
  FTiles[9] := NewTile(G, 'Paliwo w baku [%]', $2F);
  FTiles[10] := NewTile(G, 'Akumulator [V]', -1);
  FTiles[11] := NewTile(G, 'Przebieg z ECU [km]', $A6);

  FLblFuelInfo := AddWrapLabel(S, '', 12, False, COLOR_GRAY);
  FLblFuelInfo.Margins.Top := 8;
  FLblOilInfo := AddWrapLabel(S, '', 12, False, COLOR_GRAY);
  FLblOilInfo.Margins.Top := 6;
  FLblOilInfo.Margins.Bottom := 12;

  { ---------- Diagnoza ---------- }
  S := NewScroll(FTabObdDiag);
  FLblCarInfo := AddWrapLabel(S, '', 13, False, COLOR_DARK);
  FLblCarInfo.Margins.Top := 8;

  AddLabel(S, 'Kody usterek (Check Engine)', 16, True, COLOR_DARK, 28).Margins.Top := 12;
  AddButtonRow(S, ['Odczytaj błędy', 'Kasuj błędy'], [ReadDtcClick, ClearDtcClick]);
  FLblDtc := AddWrapLabel(S, 'Połącz się z adapterem i odczytaj błędy.', 14, False, COLOR_DARK);

  AddLabel(S, 'Gotowość do przeglądu (autotesty)', 16, True, COLOR_DARK, 28).Margins.Top := 12;
  FLblReadiness := AddWrapLabel(S, '', 13, False, COLOR_DARK);

  AddLabel(S, 'Parametry silnika', 16, True, COLOR_DARK, 28).Margins.Top := 12;
  G := NewTileGrid(S, Length(FDiagTiles));
  FDiagTiles[0] := NewTile(G, 'Korekta krótka [%]', $06);
  FDiagTiles[1] := NewTile(G, 'Korekta długa [%]', $07);
  FDiagTiles[2] := NewTile(G, 'Pętla lambda', $03);
  FDiagTiles[3] := NewTile(G, 'Zapłon [° przed GMP]', $0E);
  FDiagTiles[4] := NewTile(G, 'Kolektor ssący [kPa]', $0B);
  FDiagTiles[5] := NewTile(G, 'Ciśn. atmosf. [kPa]', $33);
  FDiagTiles[6] := NewTile(G, 'Sonda 1 (przed) [V]', $14);
  FDiagTiles[7] := NewTile(G, 'Sonda 2 (za kat.) [V]', $15);
  FDiagTiles[8] := NewTile(G, 'Katalizator [°C]', $3C);
  FDiagTiles[9] := NewTile(G, 'Sterownik [V]', $42);
  FDiagTiles[10] := NewTile(G, 'Praca silnika [min]', $1F);
  FDiagTiles[11] := NewTile(G, 'Od kasow. błędów [km]', $31);
  FDiagTiles[12] := NewTile(G, 'Z kontrolką [km]', $21);
  FDiagTiles[13] := NewTile(G, 'Rozgrzania od kasow.', $30);
  L := AddWrapLabel(S,
    'Korekty paliwa: do ±10% to norma. Stale na plusie (mieszanka uboga) – szukaj nieszczelności ' +
    'dolotu albo słabej pompy paliwa; stale na minusie – cieknących wtryskiwaczy lub zużytej sondy. ' +
    'Pętla lambda „zamknięta” oznacza normalną pracę; przy zimnym silniku i pełnym gazie bywa otwarta.' +
    sLineBreak +
    'Zapłon wyraźnie cofający się pod obciążeniem może oznaczać spalanie stukowe (np. słabe paliwo). ' +
    'Sonda 1 powinna stale zmieniać się między 0,1 a 0,9 V, sonda 2 – trzymać się w okolicy 0,6–0,7 V.' +
    sLineBreak +
    'Mały dystans od skasowania błędów przy dużym przebiegu auta to sygnał, że ktoś niedawno kasował błędy.',
    12, False, COLOR_GRAY);
  L.Margins.Top := 8;

  AddLabel(S, 'Co udostępnia Twoje auto', 16, True, COLOR_DARK, 28).Margins.Top := 12;
  FLblSupported := AddWrapLabel(S, '', 13, False, COLOR_DARK);
  FLblSupported.Margins.Bottom := 16;
end;

procedure TFormMain.BuildLogTab;
var
  Top: TLayout;
  B: TButton;
begin
  Top := TLayout.Create(Self);
  Top.Parent := FTabLog;
  Top.Align := TAlignLayout.Top;
  Top.Height := 48;
  B := TButton.Create(Self);
  B.Parent := Top;
  B.Align := TAlignLayout.Left;
  B.Width := 56;
  B.Text := '<';
  B.Margins.Rect := RectF(6, 4, 0, 4);
  B.OnClick := PrevMonthClick;
  B := TButton.Create(Self);
  B.Parent := Top;
  B.Align := TAlignLayout.Right;
  B.Width := 56;
  B.Text := '>';
  B.Margins.Rect := RectF(0, 4, 6, 4);
  B.OnClick := NextMonthClick;
  FLblMonth := TLabel.Create(Self);
  FLblMonth.Parent := Top;
  FLblMonth.Align := TAlignLayout.Client;
  StyleText(FLblMonth, 18, True, COLOR_DARK);
  FLblMonth.TextSettings.HorzAlign := TTextAlign.Center;

  FLblLogSummary := TLabel.Create(Self);
  FLblLogSummary.Parent := FTabLog;
  FLblLogSummary.Position.Y := 100;
  FLblLogSummary.Align := TAlignLayout.Top;
  FLblLogSummary.Height := 40;
  FLblLogSummary.Margins.Rect := RectF(10, 0, 10, 0);
  FLblLogSummary.WordWrap := True;
  StyleText(FLblLogSummary, 13, False, COLOR_GRAY);

  AddButtonRow(FTabLog, ['Dodaj ręcznie', 'Eksportuj miesiąc'], [AddTripClick, ExportClick],
    TAlignLayout.Bottom);

  FListTrips := TListBox.Create(Self);
  FListTrips.Parent := FTabLog;
  FListTrips.Align := TAlignLayout.Client;
  FListTrips.OnItemClick := TripItemClick;
end;

procedure TFormMain.BuildTripEditor;
var
  S: TVertScrollBox;
begin
  FTripEditor := TRectangle.Create(Self);
  FTripEditor.Parent := Self;
  FTripEditor.Align := TAlignLayout.Contents;
  FTripEditor.Fill.Color := TAlphaColors.White;
  FTripEditor.Stroke.Kind := TBrushKind.None;
  FTripEditor.Visible := False;
  S := NewScroll(FTripEditor);
  FLblEditorTitle := AddLabel(S, 'Przejazd', 20, True, COLOR_DARK, 36);
  FLblEditorTitle.Margins.Top := 10;
  AddButtonRow(S, ['Zapisz', 'Usuń', 'Anuluj'], [TripEditorSave, TripEditorDelete, TripEditorCancel]);
  FDeTrip := AddDate(S, 'Data przejazdu');
  FEdTripPurpose := AddEdit(S, 'Cel wyjazdu');
  FEdTripRoute := AddEdit(S, 'Opis trasy (skąd – dokąd)');
  FEdTripOdoStart := AddEdit(S, 'Licznik – początek (km)', TVirtualKeyboardType.NumberPad);
  FEdTripOdoEnd := AddEdit(S, 'Licznik – koniec (km)', TVirtualKeyboardType.NumberPad);
  FEdTripDriver := AddEdit(S, 'Kierowca (imię i nazwisko)');
  AddLabel(S, 'Liczba km w ewidencji = licznik koniec − licznik początek.', 12, False, COLOR_GRAY, 36)
    .Margins.Top := 10;
end;

procedure TFormMain.BuildCostsTab;
var
  S: TVertScrollBox;
begin
  S := NewScroll(FTabCosts);
  AddLabel(S, 'Nowy wydatek', 18, True, COLOR_DARK, 30).Margins.Top := 8;
  FDeExp := AddDate(S, 'Data');
  FCbExpCat := AddCombo(S, 'Kategoria', ExpenseCategories);
  FEdExpAmount := AddEdit(S, 'Kwota (zł)', TVirtualKeyboardType.DecimalNumberPad);
  FEdExpLiters := AddEdit(S, 'Litry (tylko paliwo)', TVirtualKeyboardType.DecimalNumberPad);
  FChkFull := TCheckBox.Create(Self);
  Stack(FChkFull, S, 6);
  FChkFull.Height := 32;
  FChkFull.Text := 'Zatankowano do pełna (potrzebne do średniego spalania)';
  FChkFull.IsChecked := True;
  FEdExpOdo := AddEdit(S, 'Stan licznika (km)', TVirtualKeyboardType.NumberPad);
  FEdExpNote := AddEdit(S, 'Notatka', TVirtualKeyboardType.Default, 'np. stacja, zakres serwisu');
  AddButton(S, 'Zapisz wydatek', SaveExpenseClick);

  AddLabel(S, 'Podsumowanie', 18, True, COLOR_DARK, 30).Margins.Top := 16;
  FLblExpSummary := AddLabel(S, '', 14, False, COLOR_DARK, 100);
  AddLabel(S, 'Ostatnie wydatki (dotknij, aby usunąć)', 14, True, COLOR_DARK, 26).Margins.Top := 12;
  FExpRows := TLayout.Create(Self);
  Stack(FExpRows, S, 4);
  FExpRows.Height := 10;
end;

procedure TFormMain.BuildSettingsTab;
var
  S: TVertScrollBox;
begin
  S := NewScroll(FTabSettings);
  AddLabel(S, 'Pojazd', 18, True, COLOR_DARK, 30).Margins.Top := 8;
  FEdPlate := AddEdit(S, 'Numer rejestracyjny', TVirtualKeyboardType.Default, 'np. KR 12345');
  FEdVehicle := AddEdit(S, 'Marka i model', TVirtualKeyboardType.Default, 'np. Skoda Octavia 2.0 TDI');
  FCbFuel := AddCombo(S, 'Rodzaj paliwa', ['Benzyna', 'Diesel', 'LPG']);
  FEdEngineCc := AddEdit(S, 'Pojemność silnika [cm³]', TVirtualKeyboardType.NumberPad, 'np. 1368');
  FEdFuelCorr := AddEdit(S, 'Korekta spalania z czujników [%]', TVirtualKeyboardType.NumberPad, '100');
  AddWrapLabel(S, 'Pojemność jest potrzebna do liczenia spalania w autach bez przepływomierza powietrza ' +
    '(np. 1368 dla silnika 1.4). Korekta: jeśli aplikacja pokazuje o 10% mniej, niż wychodzi ' +
    'z tankowania do pełna, wpisz 110.', 12, False, COLOR_GRAY);
  FCbGears := AddCombo(S, 'Liczba biegów do przodu (rozpoznawanie biegu)', ['4', '5', '6', '7', '8']);
  FCbGears.ItemIndex := 1;
  FLblGearLearn := AddLabel(S, '', 12, False, COLOR_GRAY, 36);
  AddButton(S, 'Ucz się biegów od nowa', ResetGearClick);

  AddLabel(S, 'Ewidencja przebiegu', 18, True, COLOR_DARK, 30).Margins.Top := 16;
  FEdDriver := AddEdit(S, 'Kierowca (imię i nazwisko)');
  FDeEvStart := AddDate(S, 'Dzień rozpoczęcia prowadzenia ewidencji');
  FEdOdoStart := AddEdit(S, 'Stan licznika w dniu rozpoczęcia (km)', TVirtualKeyboardType.NumberPad);

  AddLabel(S, 'Przypomnienia', 18, True, COLOR_DARK, 30).Margins.Top := 16;
  FEdOcDate := AddEdit(S, 'OC ważne do', TVirtualKeyboardType.NumbersAndPunctuation, 'dd.mm.rrrr');
  FEdInspDate := AddEdit(S, 'Przegląd techniczny ważny do', TVirtualKeyboardType.NumbersAndPunctuation, 'dd.mm.rrrr');
  FEdOilKm := AddEdit(S, 'Następna wymiana oleju przy (km)', TVirtualKeyboardType.NumberPad);

  AddLabel(S, 'Adapter OBD2 (ELM327 Bluetooth)', 18, True, COLOR_DARK, 30).Margins.Top := 16;
  FCbAdapter := AddCombo(S, 'Sparowany adapter', []);
  AddButton(S, 'Odśwież listę sparowanych urządzeń', RefreshAdaptersClick);
  AddLabel(S, 'Najpierw sparuj adapter w ustawieniach Bluetooth telefonu (PIN zwykle 1234 lub 0000).',
    12, False, COLOR_GRAY, 36);

  AddButton(S, 'Zapisz ustawienia', SaveSettingsClick).Margins.Top := 16;
  AddLabel(S, 'Dane są przechowywane tylko na tym telefonie.', 12, False, COLOR_GRAY, 40);
end;

{ ====================================================================== }
{ Cykl życia formularza                                                  }
{ ====================================================================== }

procedure TFormMain.FormCreate(Sender: TObject);
var
  AppEvents: IFMXApplicationEventService;
begin
  // Na Androidzie FormCreate działa jeszcze pod ekranem startowym (logo Delphi).
  // Tutaj tylko budujemy interfejs i otwieramy bazę. Usługi systemowe (Bluetooth,
  // uprawnienia, ekran) uruchamia StartupTick, gdy formularz jest już widoczny.
  Application.OnException := AppException;
  FObdValues.Clear;
  FOilEst.Reset;
  FMonth := StartOfTheMonth(Date);
  OnKeyUp := FormKeyUp;

  FLocation := TLocationSensor.Create(Self);
  FLocation.Active := False;
  FLocation.Accuracy := 5;
  FLocation.Distance := 0;
  FLocation.OnLocationChanged := LocationChanged;

  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 1000;
  FTimer.OnTimer := TimerTick;

  BuildUI;
  FTabs.OnChange := ObdTabsChange;
  ResetObdInfo;

  FGear := TGearEstimator.Create(5);
  FGearFilter.Reset;
  try
    FDb := TGarazDb.Create(System.IOUtils.TPath.Combine(DataDir, 'garaz.db'));
    LoadSettings;
    // przełożenia nauczone podczas poprzednich jazd
    FGear.GearCount := FCbGears.ItemIndex + 4;
    FGear.LoadFromString(FDb.GetSetting('gear_hist'));
  except
    on E: Exception do
      FStartupError := 'Baza danych: ' + E.Message;
  end;
  UpdateGearLearnLabel;

  if TPlatformServices.Current.SupportsPlatformService(IFMXApplicationEventService, AppEvents) then
    AppEvents.SetApplicationEventHandler(AppEvent);

  FStartupTimer := TTimer.Create(Self);
  FStartupTimer.Interval := 300;
  FStartupTimer.OnTimer := StartupTick;
  FStartupTimer.Enabled := True;
end;

procedure TFormMain.StartupTick(Sender: TObject);

  procedure Step(const AName: string; const AProc: TProc);
  begin
    try
      AProc();
    except
      on E: Exception do
      begin
        if FStartupError <> '' then
          FStartupError := FStartupError + sLineBreak;
        FStartupError := FStartupError + AName + ': ' + E.Message;
      end;
    end;
  end;

begin
  FStartupTimer.Enabled := False;
  if FDb <> nil then
  begin
    Step('Wczytanie danych', procedure begin RefreshAll; end);
    Step('Bluetooth', procedure begin RefreshAdapters(False); end);
    Step('Wznowienie przejazdu', procedure begin RestoreTripState; end);
  end;
  if FStartupError <> '' then
    ShowMsg('Problem przy starcie aplikacji:' + sLineBreak + FStartupError);
end;

procedure TFormMain.AppException(Sender: TObject; E: Exception);
begin
  // Zamiast cichego zawieszenia pokazujemy treść błędu.
  ShowMsg('Błąd: ' + E.Message);
end;

procedure TFormMain.FormDestroy(Sender: TObject);
begin
  if FTripActive then
    SaveTripState;
  if FObd <> nil then
  begin
    FObd.Terminate;
    FObd := nil;
  end;
  if FLocation <> nil then
    FLocation.Active := False;
  SaveGearLearning;
  FreeAndNil(FDb);
  FreeAndNil(FGear);
end;

function TFormMain.AppEvent(AAppEvent: TApplicationEvent; AContext: TObject): Boolean;
begin
  if AAppEvent in [TApplicationEvent.EnteredBackground, TApplicationEvent.WillTerminate] then
  begin
    if FTripActive then
      SaveTripState;
    SaveGearLearning;
  end;
  Result := True;
end;

procedure TFormMain.FormKeyUp(Sender: TObject; var Key: Word; var KeyChar: Char; Shift: TShiftState);
begin
  if Key <> vkHardwareBack then
    Exit;
  if FTripEditor.Visible then
  begin
    FTripEditor.Visible := False;
    Key := 0;
  end
  else if FTabs.ActiveTab <> FTabTrip then
  begin
    FTabs.ActiveTab := FTabTrip;
    Key := 0;
  end
  else if FTripActive then
  begin
    ShowMsg('Przejazd trwa. Zakończ go przyciskiem STOP.');
    Key := 0;
  end;
end;

procedure TFormMain.ShowMsg(const AMsg: string);
begin
  TDialogService.ShowMessage(AMsg);
end;

procedure TFormMain.Confirm(const AMsg: string; const AOnYes: TProc);
begin
  TDialogService.MessageDialog(AMsg, TMsgDlgType.mtConfirmation, [TMsgDlgBtn.mbYes, TMsgDlgBtn.mbNo],
    TMsgDlgBtn.mbNo, 0,
    procedure(const AResult: TModalResult)
    begin
      if AResult = mrYes then
        AOnYes();
    end);
end;

procedure TFormMain.KeepScreenOn(AOn: Boolean);
begin
{$IFDEF ANDROID}
  CallInUIThread(
    procedure
    begin
      if AOn then
        TAndroidHelper.Activity.getWindow.addFlags(TJWindowManager_LayoutParams.JavaClass.FLAG_KEEP_SCREEN_ON)
      else
        TAndroidHelper.Activity.getWindow.clearFlags(TJWindowManager_LayoutParams.JavaClass.FLAG_KEEP_SCREEN_ON);
    end);
{$ENDIF}
end;

procedure TFormMain.RefreshAll;
begin
  if Trim(FEdStartOdo.Text) = '' then
    FEdStartOdo.Text := IntToStr(FDb.LastOdometer);
  UpdateTripUI;
  UpdateTiles;
  RefreshLog;
  RefreshExpenses;
  RefreshReminders;
end;

procedure TFormMain.RefreshReminders;
var
  S: string;
  Lines, OilKm, Odo: Integer;

  procedure Add(const AText: string);
  begin
    if S <> '' then
      S := S + sLineBreak;
    S := S + AText;
    Inc(Lines);
  end;

  procedure CheckDate(const AKey, AName: string);
  var
    D: TDateTime;
    Days: Integer;
  begin
    D := IsoToDate(FDb.GetSetting(AKey), 0);
    if D = 0 then
      Exit;
    Days := Trunc(D) - Trunc(Date);
    if Days < 0 then
      Add('⚠ ' + AName + ' – termin minął ' + FmtDate(D) + '!')
    else if Days <= 30 then
      Add(Format('⚠ %s – zostało %d dni (%s)', [AName, Days, FmtDate(D)]));
  end;

begin
  S := '';
  Lines := 0;
  CheckDate('oc_date', 'Ubezpieczenie OC');
  CheckDate('insp_date', 'Przegląd techniczny');
  OilKm := StrToIntDef(FDb.GetSetting('oil_km'), 0);
  if OilKm > 0 then
  begin
    Odo := FDb.LastOdometer;
    if Odo >= OilKm then
      Add(Format('⚠ Wymiana oleju – przekroczono o %d km', [Odo - OilKm]))
    else if OilKm - Odo <= 1000 then
      Add(Format('⚠ Wymiana oleju za %d km', [OilKm - Odo]));
  end;
  FLblReminders.Text := S;
  FLblReminders.Visible := S <> '';
  FLblReminders.Height := Lines * 22 + 6;
end;

{ ====================================================================== }
{ Trasa i GPS                                                            }
{ ====================================================================== }

procedure TFormMain.RequestLocationPermission;
begin
  PermissionsService.RequestPermissions([PERM_FINE, PERM_COARSE], PermissionsResult);
end;

procedure TFormMain.PermissionsResult(Sender: TObject; const APermissions: TArray<string>;
  const AGrantResults: TArray<TPermissionStatus>);
begin
  if not (FTripActive or FStartAfterPermission) then
    Exit;
  if PermissionsService.IsPermissionGranted(PERM_FINE) then
  begin
    if FStartAfterPermission then
    begin
      FStartAfterPermission := False;
      StartTrip;
    end
    else
      FLocation.Active := True;
  end
  else
  begin
    FStartAfterPermission := False;
    ShowMsg('Bez dostępu do lokalizacji aplikacja nie policzy kilometrów. ' +
      'Włącz uprawnienie „Lokalizacja” w ustawieniach aplikacji.');
  end;
end;

procedure TFormMain.TripButtonClick(Sender: TObject);
begin
  if FTripActive then
    StopTrip
  else if PermissionsService.IsPermissionGranted(PERM_FINE) then
    StartTrip
  else
  begin
    FStartAfterPermission := True;
    RequestLocationPermission;
  end;
end;

procedure TFormMain.StartTrip;
var
  Odo: Integer;
begin
  Odo := ParseIntDef(FEdStartOdo.Text, FDb.LastOdometer);
  if (FObd <> nil) and not IsNan(FObdValues.OdometerKm) then
    Odo := Round(FObdValues.OdometerKm);
  FEdStartOdo.Text := IntToStr(Odo);
  FTripActive := True;
  FTripStart := Now;
  FTripDistM := 0;
  FHasLast := False;
  FHasStartCoord := False;
  FTickCount := 0;
  FLocation.Active := True;
  FTimer.Enabled := True;
  KeepScreenOn(True);
  FLblGps.Text := 'GPS: szukam sygnału...';
  UpdateTripUI;
  SaveTripState;
end;

procedure TFormMain.StopTrip;
begin
  if FTripDistM < 100 then
    TDialogService.MessageDialog('Przejechano mniej niż 100 m. Zapisać ten przejazd?',
      TMsgDlgType.mtConfirmation, [TMsgDlgBtn.mbYes, TMsgDlgBtn.mbNo], TMsgDlgBtn.mbNo, 0,
      procedure(const AResult: TModalResult)
      begin
        FinishTrip(AResult = mrYes);
      end)
  else
    FinishTrip(True);
end;

procedure TFormMain.FinishTrip(ASave: Boolean);
var
  T: TTrip;
  Info: string;
begin
  FTripActive := False;
  FLocation.Active := False;
  FTimer.Enabled := False;
  KeepScreenOn(False);
  FDb.SetSetting('trip_active', '0');
  Info := 'Przejazd anulowany';
  if ASave then
  begin
    T := Default(TTrip);
    T.StartTime := FTripStart;
    T.EndTime := Now;
    T.StartOdo := ParseIntDef(FEdStartOdo.Text, FDb.LastOdometer);
    T.DistanceKm := FTripDistM / 1000;
    if (FObd <> nil) and not IsNan(FObdValues.OdometerKm) and (Round(FObdValues.OdometerKm) >= T.StartOdo) then
      T.EndOdo := Round(FObdValues.OdometerKm)
    else
      T.EndOdo := T.StartOdo + Round(T.DistanceKm);
    T.Purpose := Trim(FEdPurpose.Text);
    T.Route := BuildRoute(FEdFrom.Text, FEdTo.Text);
    T.Driver := FDb.GetSetting('driver');
    FDb.SaveTrip(T);
    FEdStartOdo.Text := IntToStr(T.EndOdo);
    if FDb.GetTrip(T.Id, T) then
      Info := Format('Zapisano przejazd nr %d: %d km', [T.Nr, T.Km])
    else
      Info := Format('Zapisano przejazd: %d km', [T.Km]);
    // „Dokąd” uzupełnimy z GPS, gdy geokoder zwróci adres
    if (Trim(FEdTo.Text) = '') and FHasLast then
    begin
      FGeoFrom := FEdFrom.Text;
      RequestGeocode(2, FLastCoord, T.Id);
    end;
    FEdPurpose.Text := '';
    FEdFrom.Text := '';
    FEdTo.Text := '';
  end;
  UpdateTripUI;
  FLblGps.Text := Info;
  RefreshLog;
  RefreshExpenses;
  RefreshReminders;
end;

procedure TFormMain.UpdateTripUI;
var
  Spd: Double;
begin
  FLblDistance.Text := FmtNum(FTripDistM / 1000, 1) + ' km';
  if FTripActive then
  begin
    FLblTime.Text := 'Czas jazdy: ' + FmtDuration(SecondsBetween(Now, FTripStart));
    Spd := NaN;
    if (FObd <> nil) and not IsNan(FObdValues.SpeedKmh) then
      Spd := FObdValues.SpeedKmh
    else if FLocation.Sensor <> nil then
    begin
      Spd := FLocation.Sensor.Speed;
      if not IsNan(Spd) then
        Spd := Spd * 3.6;
    end;
    FLblSpeed.Text := 'Prędkość: ' + FmtNum(Spd, 0) + ' km/h';
    FLblBtnTrip.Text := '■  STOP – zakończ przejazd';
    FBtnTrip.Fill.Color := COLOR_RED;
  end
  else
  begin
    FLblTime.Text := 'Czas jazdy: 00:00:00';
    FLblSpeed.Text := 'Prędkość: — km/h';
    FLblBtnTrip.Text := '▶  START – rozpocznij przejazd';
    FBtnTrip.Fill.Color := COLOR_GREEN;
  end;
end;

procedure TFormMain.LocationChanged(Sender: TObject; const OldLocation, NewLocation: TLocationCoord2D);
var
  D, Dt, Err: Double;
  NowT: TDateTime;
begin
  if not FTripActive or IsNan(NewLocation.Latitude) or IsNan(NewLocation.Longitude) then
    Exit;
  Err := NaN;
  if FLocation.Sensor <> nil then
    Err := FLocation.Sensor.ErrorRadius;
  if not IsNan(Err) and (Err > 40) then
  begin
    FLblGps.Text := Format('GPS: słaby sygnał (±%d m)', [Round(Err)]);
    Exit;
  end;
  NowT := Now;
  if not FHasStartCoord then
  begin
    FHasStartCoord := True;
    if Trim(FEdFrom.Text) = '' then
      RequestGeocode(1, NewLocation, 0);
  end;
  if FHasLast then
  begin
    D := HaversineM(FLastCoord, NewLocation);
    if D < 5 then
      Exit; // drgania pozycji na postoju – czekamy na większy ruch
    Dt := SecondSpan(NowT, FLastFix);
    if (Dt > 0) and (D / Dt > 70) then
    begin
      // skok powyżej 250 km/h – błędny odczyt, nie doliczamy
      FLastCoord := NewLocation;
      FLastFix := NowT;
      Exit;
    end;
    FTripDistM := FTripDistM + D;
  end;
  FLastCoord := NewLocation;
  FLastFix := NowT;
  FHasLast := True;
  if IsNan(Err) then
    FLblGps.Text := 'GPS: OK'
  else
    FLblGps.Text := Format('GPS: OK (±%d m)', [Round(Err)]);
  UpdateTripUI;
end;

procedure TFormMain.TimerTick(Sender: TObject);
begin
  UpdateTripUI;
  Inc(FTickCount);
  if FTickCount mod 30 = 0 then
    SaveTripState;
end;

procedure TFormMain.SaveTripState;
begin
  if not FTripActive then
    Exit;
  FDb.SetSetting('trip_active', '1');
  FDb.SetSetting('trip_start', FloatToStr(FTripStart, TFormatSettings.Invariant));
  FDb.SetSetting('trip_dist', FloatToStr(FTripDistM, TFormatSettings.Invariant));
  FDb.SetSetting('trip_odo', FEdStartOdo.Text);
  FDb.SetSetting('trip_purpose', FEdPurpose.Text);
  FDb.SetSetting('trip_from', FEdFrom.Text);
end;

procedure TFormMain.RestoreTripState;
begin
  // Android może zamknąć aplikację w tle – wtedy wznawiamy przerwany przejazd.
  if FDb.GetSetting('trip_active') <> '1' then
    Exit;
  FTripStart := StrToFloatDef(FDb.GetSetting('trip_start'), Now, TFormatSettings.Invariant);
  FTripDistM := StrToFloatDef(FDb.GetSetting('trip_dist'), 0, TFormatSettings.Invariant);
  FEdStartOdo.Text := FDb.GetSetting('trip_odo');
  FEdPurpose.Text := FDb.GetSetting('trip_purpose');
  FEdFrom.Text := FDb.GetSetting('trip_from');
  FTripActive := True;
  FHasLast := False;
  FHasStartCoord := True;
  FTimer.Enabled := True;
  KeepScreenOn(True);
  if PermissionsService.IsPermissionGranted(PERM_FINE) then
    FLocation.Active := True
  else
    RequestLocationPermission; // wynik obsłuży PermissionsResult (FTripActive = True)
  FLblGps.Text := 'Wznowiono przerwany przejazd';
end;

procedure TFormMain.RequestGeocode(ATarget: Integer; const ACoord: TLocationCoord2D; ATripId: Integer);
begin
  try
    if (TGeocoder.Current = nil) or not TGeocoder.Current.Supported or TGeocoder.Current.Geocoding then
      Exit;
    FGeoTarget := ATarget;
    FGeoTripId := ATripId;
    TGeocoder.Current.OnGeocodeReverse := GeocodeReverse;
    TGeocoder.Current.GeocodeReverse(ACoord);
  except
    FGeoTarget := 0; // brak internetu / usług Google – pole zostaje do uzupełnienia ręcznie
  end;
end;

procedure TFormMain.GeocodeReverse(const Address: TCivicAddress);
var
  Place: string;
  Target: Integer;
begin
  Target := FGeoTarget;
  FGeoTarget := 0;
  if Address = nil then
    Exit;
  Place := Address.Locality;
  if Place = '' then
    Place := Address.SubAdminArea;
  if Place = '' then
    Place := Address.AdminArea;
  if Address.Thoroughfare <> '' then
  begin
    if Place <> '' then
      Place := Place + ', ';
    Place := Place + Address.Thoroughfare;
  end;
  if Place = '' then
    Exit;
  case Target of
    1:
      if Trim(FEdFrom.Text) = '' then
        FEdFrom.Text := Place;
    2:
      begin
        FDb.UpdateTripRoute(FGeoTripId, BuildRoute(FGeoFrom, Place));
        RefreshLog;
      end;
  end;
end;

{ ====================================================================== }
{ OBD                                                                    }
{ ====================================================================== }

procedure TFormMain.ObdButtonClick(Sender: TObject);
var
  Adapter: string;
begin
  if FObd <> nil then
  begin
    DisconnectObd;
    Exit;
  end;
  Adapter := FDb.GetSetting('adapter');
  if Adapter = '' then
  begin
    ShowMsg('Wybierz adapter OBD w zakładce Opcje (najpierw sparuj go w ustawieniach Bluetooth telefonu).');
    FTabs.ActiveTab := FTabSettings;
    Exit;
  end;
  try
    if TBluetoothManager.Current = nil then // inicjalizacja menedżera w wątku głównym
      raise Exception.Create('brak menedżera Bluetooth');
  except
    on E: Exception do
    begin
      ShowMsg('Bluetooth niedostępny: ' + E.Message);
      Exit;
    end;
  end;
  FObd := TObdClient.Create(Adapter, TFuelKind(EnsureRange(StrToIntDef(FDb.GetSetting('fuel', '0'), 0), 0, 2)));
  FObd.PreferredProtocol := FDb.GetSetting('obd_proto');
  FObd.EngineCc := StrToIntDef(FDb.GetSetting('engine_cc'), 0);
  FObd.FuelFactor := EnsureRange(StrToIntDef(FDb.GetSetting('fuel_corr', '100'), 100), 50, 200) / 100;
  FObd.OnStatus := ObdStatus;
  FObd.OnData := ObdData;
  FObd.OnDtc := ObdDtc;
  FObd.OnInfo := ObdInfo;
  FObd.OnTerminate := ObdTerminated;
  UpdateDiagMode;
  FObd.Start;
  FBtnObd.Text := 'Rozłącz';
  FLblObdStatus.Text := 'Łączenie...';
end;

procedure TFormMain.DisconnectObd;
begin
  if FObd = nil then
    Exit;
  // Wątek sam się zwolni (FreeOnTerminate). Spóźnione zdarzenia z niego
  // zignorujemy, bo Sender nie będzie już równy FObd.
  FObd.Terminate;
  FObd := nil;
  FObdValues.Clear;
  ResetObdInfo;
  UpdateGear;
  SaveGearLearning;
  FLblObdStatus.Text := 'Rozłączono';
  FBtnObd.Text := 'Połącz z OBD';
end;

procedure TFormMain.ObdStatus(Sender: TObject; AState: TObdState; const AMsg: string);
begin
  if Sender <> FObd then
    Exit;
  FLblObdStatus.Text := AMsg;
  case AState of
    osConnected:
      begin
        FLblObdStatus.TextSettings.FontColor := COLOR_GREEN;
        // następnym razem zaczniemy od protokołu, który zadziałał
        if (FObd.Protocol <> '') and (FDb <> nil) then
          FDb.SetSetting('obd_proto', FObd.Protocol);
      end;
    osError:
      FLblObdStatus.TextSettings.FontColor := COLOR_RED;
  else
    FLblObdStatus.TextSettings.FontColor := COLOR_DARK;
  end;
end;

procedure TFormMain.ObdData(Sender: TObject; const AValues: TObdValues);
begin
  if Sender <> FObd then
    Exit;
  FObdValues := AValues;
  FOilEst.Update(AValues.CoolantC, TThread.GetTickCount);
  UpdateTiles;
  UpdateGear;
end;

procedure TFormMain.ObdDtc(Sender: TObject; const ACodes: TArray<string>; const AInfo: string);
var
  S, C: string;
begin
  if Sender <> FObd then
    Exit;
  S := AInfo;
  for C in ACodes do
    S := S + sLineBreak + C + ' – ' + DtcDescription(C);
  FLblDtc.Text := S;
end;

procedure TFormMain.ObdTerminated(Sender: TObject);
begin
  if Sender <> FObd then
    Exit;
  FObd := nil;
  FBtnObd.Text := 'Połącz z OBD';
  FObdValues.Clear;
  ResetObdInfo;
  UpdateGear;
  SaveGearLearning;
end;

procedure TFormMain.ObdInfo(Sender: TObject; const AInfo: TObdInfo);
begin
  if Sender <> FObd then
    Exit;
  FObdInfo := AInfo;
  FHasInfo := True;
  UpdateInfoLabels;
  UpdateTiles;
end;

procedure TFormMain.ObdTabsChange(Sender: TObject);
begin
  UpdateDiagMode;
end;

procedure TFormMain.UpdateDiagMode;
begin
  // parametry diagnostyczne odpytujemy tylko wtedy, gdy ktoś na nie patrzy –
  // inaczej spowalniałyby odświeżanie obrotów i prędkości
  if (FObd <> nil) and (FTabs <> nil) and (FObdTabs <> nil) then
    FObd.DiagMode := (FTabs.ActiveTab = FTabObd) and (FObdTabs.ActiveTab = FTabObdDiag);
end;

procedure TFormMain.ResetObdInfo;
begin
  FHasInfo := False;
  FObdInfo := Default(TObdInfo);
  FOilEst.Reset;
  UpdateInfoLabels;
  UpdateTiles;
end;

procedure TFormMain.UpdateInfoLabels;
var
  R: TObdReadiness;
  M: TObdMonitor;
  Done, Pending, S, List: string;
  P, N: Integer;
  RealOil: Boolean;
begin
  if not FHasInfo then
  begin
    FLblFuelInfo.Text := 'Spalanie: auto podaje je wprost albo aplikacja liczy je z przepływomierza ' +
      'powietrza lub z ciśnienia w kolektorze ssącym. Po połączeniu zobaczysz, która metoda działa w Twoim aucie.';
    FLblFuelInfo.TextSettings.FontColor := COLOR_GRAY;
    FLblOilInfo.Text := 'Olej: jeśli auto nie podaje temperatury oleju, aplikacja szacuje ją z temperatury ' +
      'płynu i czasu jazdy. Niebieski kafelek oznacza niedogrzany olej – jedź wtedy spokojnie, bez wysokich obrotów.';
    FLblCarInfo.Text := 'Połącz się z autem, aby odczytać VIN, gotowość do przeglądu i parametry silnika. ' +
      'Parametry z tej zakładki są odświeżane tylko wtedy, gdy ją oglądasz.';
    FLblReadiness.Text := '—';
    FLblReadiness.TextSettings.FontColor := COLOR_DARK;
    FLblSupported.Text := 'Lista pojawi się po połączeniu z autem.';
    Exit;
  end;

  // --- spalanie ---
  FLblFuelInfo.TextSettings.FontColor := COLOR_GRAY;
  case FObdInfo.FuelMethod of
    fmEcu:
      FLblFuelInfo.Text := 'Spalanie podaje sterownik silnika.';
    fmMaf:
      FLblFuelInfo.Text := 'Spalanie liczone z przepływomierza powietrza (MAF). Jeśli różni się od ' +
        'wyniku tankowania do pełna, ustaw korektę w Opcjach.';
    fmMap:
      FLblFuelInfo.Text := Format('Twoje auto nie ma przepływomierza powietrza, więc spalanie liczone jest ' +
        'z ciśnienia w kolektorze, obrotów i pojemności silnika (%d cm³). To szacunek – porównaj go ' +
        'z tankowaniem do pełna i w razie potrzeby ustaw korektę w Opcjach. Przy hamowaniu silnikiem ' +
        'spalanie spada do zera, bo sterownik odcina wtrysk.', [StrToIntDef(FDb.GetSetting('engine_cc'), 0)]);
    fmMapNoCc:
      begin
        FLblFuelInfo.Text := 'Twoje auto nie ma przepływomierza powietrza. Wpisz pojemność silnika w Opcjach ' +
          '(np. 1368 dla silnika 1.4) i połącz ponownie – spalanie będzie liczone z ciśnienia w kolektorze.';
        FLblFuelInfo.TextSettings.FontColor := COLOR_ORANGE;
      end;
  else
    if FCbFuel.ItemIndex = 1 then
      FLblFuelInfo.Text := 'Ten diesel nie podaje spalania, a z ilości powietrza nie da się go wyliczyć ' +
        '(diesel pracuje na ubogiej mieszance).'
    else
      FLblFuelInfo.Text := 'Auto nie udostępnia danych potrzebnych do wyliczenia spalania.';
  end;

  // --- olej ---
  RealOil := $5C in FObdInfo.Supported;
  if RealOil then
    FLblOilInfo.Text := 'Temperaturę oleju podaje sterownik silnika.'
  else
    FLblOilInfo.Text := 'Twoje auto nie podaje temperatury oleju przez OBD. Kafelek „Olej – szacunek” liczy ją ' +
      'z temperatury płynu i czasu jazdy (olej nagrzewa się wolniej niż płyn). Dopóki jest niebieski, ' +
      'jedź spokojnie, bez wysokich obrotów. Ciśnienia oleju standard OBD nie przewiduje.';

  // --- auto ---
  S := '';
  if FObdInfo.Vin <> '' then
    S := 'VIN: ' + FObdInfo.Vin + sLineBreak;
  S := S + 'Protokół: ' + ProtocolName(FObdInfo.Protocol);
  if (FObd <> nil) and (FObd.AdapterInfo <> '') then
    S := S + sLineBreak + 'Adapter: ' + FObd.AdapterInfo;
  FLblCarInfo.Text := S;

  // --- gotowość ---
  R := FObdInfo.Readiness;
  if not R.Valid then
  begin
    FLblReadiness.Text := 'Auto nie udostępnia stanu autotestów.';
    FLblReadiness.TextSettings.FontColor := COLOR_DARK;
  end
  else
  begin
    Done := '';
    Pending := '';
    for M in R.Monitors do
      if M.Complete then
        Done := Done + IfThen(Done <> '', ', ', '') + M.Name
      else
        Pending := Pending + IfThen(Pending <> '', ', ', '') + M.Name;
    if R.MilOn then
      S := 'Kontrolka silnika: ŚWIECI'
    else
      S := 'Kontrolka silnika: nie świeci';
    S := S + ' · zapisane błędy: ' + IntToStr(R.DtcCount);
    if Done <> '' then
      S := S + sLineBreak + 'Zakończone: ' + Done;
    if Pending <> '' then
      S := S + sLineBreak + 'W toku: ' + Pending;
    if R.Incomplete = 0 then
      S := S + sLineBreak + 'Wszystkie autotesty zakończone – sterownik nie widzi problemów z układem emisji spalin.'
    else
      S := S + sLineBreak + 'Testy „w toku” kończą się same podczas zwykłej jazdy, zwykle w ciągu kilku dni. ' +
        'Wiele niezakończonych testów oznacza niedawno skasowane błędy albo odłączony akumulator – ' +
        'przy zakupie używanego auta to sygnał ostrzegawczy.';
    FLblReadiness.Text := S;
    if R.MilOn then
      FLblReadiness.TextSettings.FontColor := COLOR_RED
    else
      FLblReadiness.TextSettings.FontColor := COLOR_DARK;
  end;

  // --- lista obsługiwanych danych ---
  N := 0;
  List := '';
  for P := 1 to 255 do
    if Byte(P) in FObdInfo.Supported then
    begin
      Inc(N);
      List := List + sLineBreak + Format('%.2X – %s', [P, PidName(P)]);
    end;
  if RealOil then
    S := 'Temperatura oleju: TAK (PID 5C).'
  else
    S := 'Temperatura oleju: nie – aplikacja pokazuje szacunek.';
  if FObdInfo.FuelMethod in [fmMap, fmMapNoCc] then
    S := S + sLineBreak + 'Przepływomierz powietrza (MAF): nie – spalanie z ciśnienia w kolektorze.';
  FLblSupported.Text := S + sLineBreak + sLineBreak + 'Udostępniane parametry: ' + IntToStr(N) +
    ' (numer PID – opis)' + List;
end;

{ ---------- rozpoznawanie biegu ---------- }

procedure TFormMain.UpdateGear;
var
  V: TObdValues;
  G: Integer;
  H: TShiftHint;
begin
  if FGear = nil then
    Exit;
  V := FObdValues;
  // każdy odczyt uczy (stabilne obroty/prędkość = jeden bieg)
  if FGear.AddSample(V.Rpm, V.SpeedKmh) then
  begin
    Inc(FGearUnsaved);
    if FGearUnsaved >= 200 then
      SaveGearLearning;
  end;
  if IsNan(V.Rpm) or IsNan(V.SpeedKmh) then
    FGearFilter.Reset; // brak danych (rozłączono) – nie trzymamy starego biegu na ekranie
  G := FGearFilter.Update(FGear.Detect(V.Rpm, V.SpeedKmh));
  if G > 0 then
    FLblGear.Text := IntToStr(G)
  else
    FLblGear.Text := '—';

  // podpowiedź pokazujemy dopiero, gdy utrzyma się przez 3 odczyty (~1–2 s)
  H := ShiftHint(G, FGear.GearCount, V.Rpm, V.ThrottlePct, V.LoadPct, FCbFuel.ItemIndex = 1);
  if H = FHintPending then
    Inc(FHintCount)
  else
  begin
    FHintPending := H;
    FHintCount := 1;
  end;
  if FHintCount < 3 then
    H := shNone;
  case H of
    shUp:
      begin
        FLblGearHint.Text := '▲ Wrzuć ' + IntToStr(G + 1);
        FLblGearHint.TextSettings.FontColor := COLOR_ORANGE;
      end;
    shDown:
      begin
        FLblGearHint.Text := '▼ Zredukuj na ' + IntToStr(G - 1);
        FLblGearHint.TextSettings.FontColor := COLOR_ORANGE;
      end;
  else
    if G > 0 then
    begin
      FLblGearHint.Text := 'Bieg w sam raz';
      FLblGearHint.TextSettings.FontColor := COLOR_GREEN;
    end
    else
      FLblGearHint.Text := '';
  end;

  if IsNan(V.Rpm) or IsNan(V.SpeedKmh) then
    FLblGearInfo.Text := 'Połącz OBD – bieg zostanie rozpoznany z obrotów i prędkości.'
  else if not FGear.Ready then
    FLblGearInfo.Text := Format('Uczę się przełożeń: znam %d z %d biegów. Jedź normalnie – ' +
      'po kilkunastu minutach jazdy bieg pojawi się sam.', [FGear.FoundGears, FGear.GearCount])
  else if (G = 0) and (V.SpeedKmh >= 5) then
    FLblGearInfo.Text := 'Luz lub wciśnięte sprzęgło.'
  else
    FLblGearInfo.Text := 'Bieg rozpoznany z obrotów i prędkości.';
end;

procedure TFormMain.UpdateGearLearnLabel;
begin
  if (FLblGearLearn = nil) or (FGear = nil) then
    Exit;
  if FGear.FoundGears = 0 then
    FLblGearLearn.Text := 'Biegi jeszcze nienauczone – połącz OBD i jedź normalnie.'
  else if FGear.Ready then
    FLblGearLearn.Text := 'Nauczone (obr/min na 1 km/h): ' + FGear.RatiosText
  else
    FLblGearLearn.Text := Format('Nauka w toku: znam %d z %d biegów.', [FGear.FoundGears, FGear.GearCount]);
end;

procedure TFormMain.SaveGearLearning;
begin
  if (FDb = nil) or (FGear = nil) or (FGearUnsaved = 0) then
    Exit;
  try
    FDb.SetSetting('gear_hist', FGear.SaveToString);
    FGearUnsaved := 0;
  except
    // zapis w tle podczas jazdy – nie przerywamy kierowcy komunikatem
    on E: Exception do
      Log.d('Zapis nauki biegów: ' + E.Message);
  end;
  UpdateGearLearnLabel;
end;

procedure TFormMain.ResetGearClick(Sender: TObject);
begin
  Confirm('Usunąć nauczone przełożenia? Przydaje się po zmianie auta, opon albo ' +
    'liczby biegów. Nauka zacznie się od nowa podczas najbliższej jazdy.',
    procedure
    begin
      FGear.Reset;
      FGear.Recompute;
      FGearFilter.Reset;
      if FDb <> nil then
        FDb.SetSetting('gear_hist', '');
      FGearUnsaved := 0;
      UpdateGearLearnLabel;
      UpdateGear;
    end);
end;

procedure TFormMain.SetTile(const T: TTile; const AText: string; AColor: TAlphaColor);
begin
  // auto nie udostępnia tego parametru – piszemy to wprost, zamiast pokazywać kreskę w nieskończoność
  if FHasInfo and (T.Pid >= 0) and not (Byte(T.Pid) in FObdInfo.Supported) then
  begin
    T.Value.Text := 'brak';
    T.Value.TextSettings.FontColor := COLOR_GRAY;
    T.Box.Fill.Color := COLOR_TILE;
    Exit;
  end;
  T.Value.Text := AText;
  T.Value.TextSettings.FontColor := COLOR_DARK;
  T.Box.Fill.Color := AColor;
end;

function FmtSigned(V: Double): string;
begin
  if IsNan(V) then
    Result := '—'
  else
    Result := FormatFloat('+0.0;-0.0;0.0', V, FS);
end;

function FmtMinSec(ASeconds: Double): string;
var
  S: Integer;
begin
  if IsNan(ASeconds) then
    Exit('—');
  S := Round(ASeconds);
  Result := Format('%d:%.2d', [S div 60, S mod 60]);
end;

// tło kafelka dla wartości, która powinna być bliska zeru (korekty paliwa)
function TrimColor(V: Double): TAlphaColor;
begin
  if IsNan(V) or (Abs(V) <= 10) then
    Result := COLOR_TILE
  else if Abs(V) <= 20 then
    Result := COLOR_AMBER
  else
    Result := COLOR_WARN;
end;

procedure TFormMain.UpdateTiles;
var
  V: TObdValues;
  C: TAlphaColor;
  Oil: Double;
  RealOil: Boolean;
begin
  V := FObdValues;
  SetTile(FTiles[0], FmtNum(V.Rpm, 0), COLOR_TILE);
  SetTile(FTiles[1], FmtNum(V.SpeedKmh, 0), COLOR_TILE);
  if not IsNan(V.CoolantC) and (V.CoolantC >= 110) then
    C := COLOR_WARN
  else
    C := COLOR_TILE;
  SetTile(FTiles[2], FmtNum(V.CoolantC, 0), C);

  // olej: prawdziwy odczyt, jeśli auto go podaje; w przeciwnym razie szacunek z płynu
  RealOil := FHasInfo and ($5C in FObdInfo.Supported);
  if RealOil then
  begin
    FTiles[3].Caption.Text := 'Olej [°C]';
    Oil := V.OilC;
    SetTile(FTiles[3], FmtNum(Oil, 0), COLOR_TILE);
  end
  else
  begin
    FTiles[3].Caption.Text := 'Olej – szacunek [°C]';
    Oil := FOilEst.Temp;
    if IsNan(Oil) then
      SetTile(FTiles[3], '—', COLOR_TILE)
    else
      SetTile(FTiles[3], '~' + FmtNum(Oil, 0), COLOR_TILE);
  end;
  if not IsNan(Oil) then
    if Oil < OIL_WARM_C then
      FTiles[3].Box.Fill.Color := COLOR_COLD
    else if RealOil and (Oil >= 130) then
      FTiles[3].Box.Fill.Color := COLOR_WARN;

  SetTile(FTiles[4], FmtNum(V.IntakeC, 0), COLOR_TILE);
  SetTile(FTiles[5], FmtNum(V.AmbientC, 0), COLOR_TILE);
  SetTile(FTiles[6], FmtNum(V.LoadPct, 0), COLOR_TILE);
  SetTile(FTiles[7], FmtNum(V.ThrottlePct, 0), COLOR_TILE);
  if not IsNan(V.FuelL100) then
  begin
    FTiles[8].Caption.Text := 'Spalanie [l/100 km]';
    SetTile(FTiles[8], FmtNum(V.FuelL100, 1), COLOR_TILE);
  end
  else
  begin
    FTiles[8].Caption.Text := 'Spalanie [l/h]';
    if FHasInfo and (FObdInfo.FuelMethod = fmNone) then
      SetTile(FTiles[8], 'brak', COLOR_TILE)
    else
      SetTile(FTiles[8], FmtNum(V.FuelLph, 1), COLOR_TILE);
  end;
  SetTile(FTiles[9], FmtNum(V.FuelLevelPct, 0), COLOR_TILE);
  if not IsNan(V.Voltage) and ((V.Voltage < 11.8) or (V.Voltage > 15.0)) then
    C := COLOR_WARN
  else
    C := COLOR_TILE;
  SetTile(FTiles[10], FmtNum(V.Voltage, 1), C);
  SetTile(FTiles[11], FmtNum(V.OdometerKm, 0), COLOR_TILE);

  UpdateDiagTiles;
end;

procedure TFormMain.UpdateDiagTiles;
var
  V: TObdValues;
  C: TAlphaColor;
begin
  V := FObdValues;
  SetTile(FDiagTiles[0], FmtSigned(V.StftPct), TrimColor(V.StftPct));
  SetTile(FDiagTiles[1], FmtSigned(V.LtftPct), TrimColor(V.LtftPct));
  if V.FuelSystem in [8, 16] then
    C := COLOR_WARN
  else
    C := COLOR_TILE;
  SetTile(FDiagTiles[2], FuelSystemText(V.FuelSystem), C);
  SetTile(FDiagTiles[3], FmtNum(V.TimingDeg, 1), COLOR_TILE);
  SetTile(FDiagTiles[4], FmtNum(V.MapKpa, 0), COLOR_TILE);
  SetTile(FDiagTiles[5], FmtNum(V.BaroKpa, 0), COLOR_TILE);
  SetTile(FDiagTiles[6], FmtNum(V.O2Volt1, 2), COLOR_TILE);
  SetTile(FDiagTiles[7], FmtNum(V.O2Volt2, 2), COLOR_TILE);
  if not IsNan(V.CatTempC) and (V.CatTempC >= 900) then
    C := COLOR_WARN
  else
    C := COLOR_TILE;
  SetTile(FDiagTiles[8], FmtNum(V.CatTempC, 0), C);
  if not IsNan(V.EcuVolt) and ((V.EcuVolt < 11.8) or (V.EcuVolt > 15.0)) then
    C := COLOR_WARN
  else
    C := COLOR_TILE;
  SetTile(FDiagTiles[9], FmtNum(V.EcuVolt, 1), C);
  SetTile(FDiagTiles[10], FmtMinSec(V.RunTimeS), COLOR_TILE);
  SetTile(FDiagTiles[11], FmtNum(V.DistClearKm, 0), COLOR_TILE);
  if not IsNan(V.DistMilKm) and (V.DistMilKm > 0) then
    C := COLOR_AMBER
  else
    C := COLOR_TILE;
  SetTile(FDiagTiles[12], FmtNum(V.DistMilKm, 0), C);
  SetTile(FDiagTiles[13], FmtNum(V.WarmupsClear, 0), COLOR_TILE);
end;

procedure TFormMain.ReadDtcClick(Sender: TObject);
begin
  if FObd = nil then
  begin
    ShowMsg('Najpierw połącz się z adapterem OBD.');
    Exit;
  end;
  FObd.RequestReadDtc;
  FLblDtc.Text := 'Odczytuję kody błędów...';
end;

procedure TFormMain.ClearDtcClick(Sender: TObject);
begin
  if FObd = nil then
  begin
    ShowMsg('Najpierw połącz się z adapterem OBD.');
    Exit;
  end;
  Confirm('Skasować kody błędów i zgasić kontrolkę Check Engine?' + sLineBreak +
    'Skasowane zostaną też dane diagnostyczne (zamrożona ramka, gotowość monitorów). ' +
    'Silnik powinien być wyłączony, zapłon włączony.',
    procedure
    begin
      if FObd <> nil then
      begin
        FObd.RequestClearDtc;
        FLblDtc.Text := 'Kasuję kody błędów...';
      end;
    end);
end;

{ ====================================================================== }
{ Ewidencja                                                              }
{ ====================================================================== }

procedure TFormMain.RefreshLog;
var
  Trips: TArray<TTrip>;
  T: TTrip;
  Item: TListBoxItem;
  TotalKm: Integer;
begin
  FLblMonth.Text := MonthNames[MonthOf(FMonth)] + ' ' + IntToStr(YearOf(FMonth));
  Trips := FDb.GetTrips(FMonth, IncMonth(FMonth, 1));
  TotalKm := 0;
  FListTrips.BeginUpdate;
  try
    FListTrips.Clear;
    for T in Trips do
    begin
      Item := TListBoxItem.Create(FListTrips);
      Item.Parent := FListTrips;
      Item.StyleLookup := 'listboxitembottomdetail';
      Item.Height := 60;
      Item.Text := Format('%d.  %s  •  %d km', [T.Nr, FormatDateTime('dd.mm hh:nn', T.StartTime, FS), T.Km]);
      Item.ItemData.Detail := IfThen(T.Purpose = '', '(brak celu – dotknij, aby uzupełnić)', T.Purpose) +
        '  |  ' + IfThen(T.Route = '', '?', T.Route);
      Item.Tag := T.Id;
      Inc(TotalKm, T.Km);
    end;
  finally
    FListTrips.EndUpdate;
  end;
  if Length(Trips) = 0 then
    FLblLogSummary.Text := 'Brak przejazdów w tym miesiącu.'
  else
    FLblLogSummary.Text := Format('Przejazdów: %d  •  Razem: %d km  •  Licznik: %d → %d',
      [Length(Trips), TotalKm, Trips[0].StartOdo, Trips[High(Trips)].EndOdo]);
end;

procedure TFormMain.PrevMonthClick(Sender: TObject);
begin
  FMonth := IncMonth(FMonth, -1);
  RefreshLog;
end;

procedure TFormMain.NextMonthClick(Sender: TObject);
begin
  FMonth := IncMonth(FMonth, 1);
  RefreshLog;
end;

procedure TFormMain.TripItemClick(const Sender: TCustomListBox; const Item: TListBoxItem);
var
  Id: Integer;
begin
  Id := Item.Tag;
  TThread.ForceQueue(nil, procedure begin OpenTripEditor(Id); end);
end;

procedure TFormMain.AddTripClick(Sender: TObject);
begin
  OpenTripEditor(0);
end;

procedure TFormMain.OpenTripEditor(AId: Integer);
var
  T: TTrip;
begin
  FEditTripId := AId;
  if (AId <> 0) and FDb.GetTrip(AId, T) then
  begin
    FLblEditorTitle.Text := Format('Przejazd nr %d', [T.Nr]);
    FDeTrip.Date := DateOf(T.StartTime);
    FEdTripPurpose.Text := T.Purpose;
    FEdTripRoute.Text := T.Route;
    FEdTripOdoStart.Text := IntToStr(T.StartOdo);
    FEdTripOdoEnd.Text := IntToStr(T.EndOdo);
    FEdTripDriver.Text := T.Driver;
  end
  else
  begin
    FEditTripId := 0;
    FLblEditorTitle.Text := 'Nowy przejazd (ręcznie)';
    FDeTrip.Date := Date;
    FEdTripPurpose.Text := '';
    FEdTripRoute.Text := '';
    FEdTripOdoStart.Text := IntToStr(FDb.LastOdometer);
    FEdTripOdoEnd.Text := '';
    FEdTripDriver.Text := FDb.GetSetting('driver');
  end;
  FTripEditor.Visible := True;
  FTripEditor.BringToFront;
end;

procedure TFormMain.TripEditorSave(Sender: TObject);
var
  T: TTrip;
  OdoS, OdoE: Integer;
  OldTime: TDateTime;
begin
  OdoS := ParseIntDef(FEdTripOdoStart.Text, -1);
  OdoE := ParseIntDef(FEdTripOdoEnd.Text, -1);
  if (OdoS < 0) or (OdoE < OdoS) then
  begin
    ShowMsg('Podaj poprawne stany licznika (koniec nie może być mniejszy niż początek).');
    Exit;
  end;
  T := Default(TTrip);
  OldTime := TimeOf(Now);
  if (FEditTripId <> 0) and FDb.GetTrip(FEditTripId, T) then
    OldTime := TimeOf(T.StartTime);
  T.Id := FEditTripId;
  T.EndTime := DateOf(FDeTrip.Date) + OldTime + Max(0.0, T.EndTime - T.StartTime);
  T.StartTime := DateOf(FDeTrip.Date) + OldTime;
  if T.EndTime < T.StartTime then
    T.EndTime := T.StartTime;
  if (T.Id = 0) or (T.StartOdo <> OdoS) or (T.EndOdo <> OdoE) then
    T.DistanceKm := OdoE - OdoS;
  T.StartOdo := OdoS;
  T.EndOdo := OdoE;
  T.Purpose := Trim(FEdTripPurpose.Text);
  T.Route := Trim(FEdTripRoute.Text);
  T.Driver := Trim(FEdTripDriver.Text);
  FDb.SaveTrip(T);
  FTripEditor.Visible := False;
  FMonth := StartOfTheMonth(T.StartTime);
  RefreshLog;
  RefreshExpenses;
  RefreshReminders;
end;

procedure TFormMain.TripEditorDelete(Sender: TObject);
var
  Id: Integer;
begin
  if FEditTripId = 0 then
  begin
    FTripEditor.Visible := False;
    Exit;
  end;
  Id := FEditTripId;
  Confirm('Usunąć ten przejazd z ewidencji?',
    procedure
    begin
      FDb.DeleteTrip(Id);
      FTripEditor.Visible := False;
      RefreshLog;
      RefreshExpenses;
    end);
end;

procedure TFormMain.TripEditorCancel(Sender: TObject);
begin
  FTripEditor.Visible := False;
end;

procedure TFormMain.ExportClick(Sender: TObject);
var
  Info: TReportInfo;
  Trips: TArray<TTrip>;
  Dir, Base, Plate, Txt, CsvPath, HtmlPath: string;
  C: Char;
begin
  Trips := FDb.GetTrips(FMonth, IncMonth(FMonth, 1));
  if Length(Trips) = 0 then
  begin
    ShowMsg('Brak przejazdów w wybranym miesiącu.');
    Exit;
  end;
  Info.Plate := FDb.GetSetting('plate');
  Info.Vehicle := FDb.GetSetting('vehicle');
  Info.Driver := FDb.GetSetting('driver');
  Info.PeriodFrom := FMonth;
  Info.PeriodTo := IncDay(IncMonth(FMonth, 1), -1);
  Info.EvidenceStart := IsoToDate(FDb.GetSetting('ev_start'), FMonth);
  Info.EvidenceStartOdo := StrToIntDef(FDb.GetSetting('odo_start'), 0);
  Info.OdoAtStart := Trips[0].StartOdo;
  Info.OdoAtEnd := Trips[High(Trips)].EndOdo;

  Plate := '';
  for C in UpperCase(Info.Plate) do
    if CharInSet(C, ['A'..'Z', '0'..'9']) then
      Plate := Plate + C;
  if Plate = '' then
    Plate := 'auto';
  Base := Format('ewidencja_%s_%.4d_%.2d', [Plate, YearOf(FMonth), MonthOf(FMonth)]);
  Dir := ExportDir;
  CsvPath := System.IOUtils.TPath.Combine(Dir, Base + '.csv');
  HtmlPath := System.IOUtils.TPath.Combine(Dir, Base + '.html');
  try
    TFile.WriteAllText(CsvPath, BuildCsv(Info, Trips), TEncoding.UTF8);
    TFile.WriteAllText(HtmlPath, BuildHtml(Info, Trips), TEncoding.UTF8);
  except
    on E: Exception do
    begin
      ShowMsg('Nie udało się zapisać plików: ' + E.Message);
      Exit;
    end;
  end;
  Txt := BuildText(Info, Trips);
  TDialogService.MessageDialog('Zapisano pliki:' + sLineBreak + CsvPath + sLineBreak + HtmlPath + sLineBreak +
    sLineBreak + 'Plik HTML otwórz w przeglądarce i wydrukuj jako PDF. Za chwilę możesz też ' +
    'udostępnić zestawienie (np. mailem do księgowej).',
    TMsgDlgType.mtInformation, [TMsgDlgBtn.mbOK], TMsgDlgBtn.mbOK, 0,
    procedure(const AResult: TModalResult)
    var
      Share: IFMXShareSheetActionsService;
    begin
      if TPlatformServices.Current.SupportsPlatformService(IFMXShareSheetActionsService, Share) then
        Share.Share(nil, Txt, nil);
    end);
end;

{ ====================================================================== }
{ Koszty                                                                 }
{ ====================================================================== }

procedure TFormMain.RefreshExpenses;
var
  M0, Y0: TDateTime;
  MonthSum, YearSum, Avg: Double;
  Km, I, N: Integer;
  S, Line, Details: string;
  Exps: TArray<TExpense>;
  E: TExpense;
  Row: TLabel;
begin
  M0 := StartOfTheMonth(Date);
  Y0 := StartOfTheYear(Date);
  MonthSum := FDb.SumExpenses(M0, IncMonth(M0, 1));
  YearSum := FDb.SumExpenses(Y0, IncYear(Y0, 1));
  S := 'Ten miesiąc: ' + FmtMoney(MonthSum) + sLineBreak + 'Ten rok: ' + FmtMoney(YearSum);
  if FDb.AvgConsumption(Avg) then
    S := S + sLineBreak + 'Średnie spalanie: ' + FmtNum(Avg, 1) + ' l/100 km'
  else
    S := S + sLineBreak + 'Średnie spalanie: potrzebne 2 tankowania „do pełna” ze stanem licznika';
  Km := FDb.TripKm(Y0, IncYear(Y0, 1));
  if Km > 0 then
    S := S + sLineBreak + Format('Koszt 1 km w tym roku: %s (na %d km z ewidencji)',
      [FmtMoney(YearSum / Km), Km]);
  FLblExpSummary.Text := S;
  FLblExpSummary.Height := 100;

  for I := FExpRows.ControlsCount - 1 downto 0 do
    FExpRows.Controls[I].Free;
  Exps := FDb.GetExpenses(IncYear(Date, -1), Date + 1);
  N := Min(Length(Exps), 50);
  for I := 0 to N - 1 do
  begin
    E := Exps[I];
    Details := '';
    if E.Liters > 0 then
    begin
      Details := FmtNum(E.Liters, 2) + ' l (' + FmtMoney(E.Amount / E.Liters) + '/l)';
      if E.FullTank then
        Details := Details + ', do pełna';
    end;
    if E.Odometer > 0 then
      Details := Details + IfThen(Details <> '', ', ', '') + 'licznik ' + IntToStr(E.Odometer);
    if E.Note <> '' then
      Details := Details + IfThen(Details <> '', ' – ', '') + E.Note;
    Line := FmtDate(E.ExpDate) + '  •  ' + E.Category + '  •  ' + FmtMoney(E.Amount) + sLineBreak + Details;
    Row := TLabel.Create(Self);
    Row.Parent := FExpRows;
    Row.Position.Y := I * 1000.0;
    Row.Align := TAlignLayout.Top;
    Row.Height := 48;
    Row.WordWrap := True;
    Row.Text := Line;
    Row.Tag := E.Id;
    Row.HitTest := True;
    Row.OnClick := ExpenseRowClick;
    Row.Margins.Bottom := 4;
    StyleText(Row, 13, False, COLOR_DARK);
  end;
  FExpRows.Height := Max(10, N * 52);
end;

procedure TFormMain.SaveExpenseClick(Sender: TObject);
var
  E: TExpense;
  A, L: Double;
begin
  if not ParseNum(FEdExpAmount.Text, A) or (A <= 0) then
  begin
    ShowMsg('Podaj kwotę.');
    Exit;
  end;
  E := Default(TExpense);
  E.ExpDate := DateOf(FDeExp.Date);
  if FCbExpCat.ItemIndex >= 0 then
    E.Category := ExpenseCategories[FCbExpCat.ItemIndex]
  else
    E.Category := 'Inne';
  E.Amount := A;
  if ParseNum(FEdExpLiters.Text, L) then
    E.Liters := L;
  E.Odometer := ParseIntDef(FEdExpOdo.Text, 0);
  E.FullTank := FChkFull.IsChecked and (E.Liters > 0);
  E.Note := Trim(FEdExpNote.Text);
  FDb.SaveExpense(E);
  FEdExpAmount.Text := '';
  FEdExpLiters.Text := '';
  FEdExpOdo.Text := '';
  FEdExpNote.Text := '';
  RefreshExpenses;
  ShowMsg('Zapisano: ' + E.Category + ', ' + FmtMoney(E.Amount));
end;

procedure TFormMain.ExpenseRowClick(Sender: TObject);
var
  Id: Integer;
  Txt: string;
begin
  Id := (Sender as TLabel).Tag;
  Txt := (Sender as TLabel).Text;
  Confirm('Usunąć wydatek?' + sLineBreak + Txt,
    procedure
    begin
      FDb.DeleteExpense(Id);
      // odświeżenie usuwa kliknięty wiersz – robimy to po zakończeniu obsługi kliknięcia
      TThread.ForceQueue(nil, procedure begin RefreshExpenses; end);
    end);
end;

{ ====================================================================== }
{ Opcje                                                                  }
{ ====================================================================== }

procedure TFormMain.LoadSettings;
var
  D: TDateTime;
begin
  FEdPlate.Text := FDb.GetSetting('plate');
  FEdVehicle.Text := FDb.GetSetting('vehicle');
  FCbFuel.ItemIndex := EnsureRange(StrToIntDef(FDb.GetSetting('fuel', '0'), 0), 0, 2);
  FEdEngineCc.Text := FDb.GetSetting('engine_cc');
  FEdFuelCorr.Text := FDb.GetSetting('fuel_corr', '100');
  FCbGears.ItemIndex := EnsureRange(StrToIntDef(FDb.GetSetting('gears', '5'), 5) - 4, 0, 4);
  FEdDriver.Text := FDb.GetSetting('driver');
  FDeEvStart.Date := IsoToDate(FDb.GetSetting('ev_start'), Date);
  FEdOdoStart.Text := FDb.GetSetting('odo_start');
  D := IsoToDate(FDb.GetSetting('oc_date'), 0);
  if D > 0 then
    FEdOcDate.Text := FmtDate(D);
  D := IsoToDate(FDb.GetSetting('insp_date'), 0);
  if D > 0 then
    FEdInspDate.Text := FmtDate(D);
  FEdOilKm.Text := FDb.GetSetting('oil_km');
end;

procedure TFormMain.SaveSettingsClick(Sender: TObject);
var
  OcDate, InspDate: TDateTime;
  Cc, Corr: Integer;
  V: Double;
begin
  OcDate := 0;
  InspDate := 0;
  Cc := 0;
  if Trim(FEdEngineCc.Text) <> '' then
  begin
    if not ParseNum(FEdEngineCc.Text, V) then
      V := 0;
    if (V > 0) and (V < 10) then
      V := V * 1000; // wpisano litry, np. „1,4”
    Cc := Round(V);
    if (Cc < 500) or (Cc > 8000) then
    begin
      ShowMsg('Pojemność silnika podaj w cm³, np. 1368.');
      Exit;
    end;
  end;
  Corr := ParseIntDef(FEdFuelCorr.Text, 100);
  if (Corr < 50) or (Corr > 200) then
  begin
    ShowMsg('Korekta spalania musi mieścić się w zakresie 50–200%.');
    Exit;
  end;
  if (Trim(FEdOcDate.Text) <> '') and not TryParseDate(FEdOcDate.Text, OcDate) then
  begin
    ShowMsg('Data OC ma niepoprawny format. Użyj dd.mm.rrrr, np. 15.03.2027.');
    Exit;
  end;
  if (Trim(FEdInspDate.Text) <> '') and not TryParseDate(FEdInspDate.Text, InspDate) then
  begin
    ShowMsg('Data przeglądu ma niepoprawny format. Użyj dd.mm.rrrr, np. 15.03.2027.');
    Exit;
  end;
  FDb.SetSetting('plate', UpperCase(Trim(FEdPlate.Text)));
  FDb.SetSetting('vehicle', Trim(FEdVehicle.Text));
  FDb.SetSetting('fuel', IntToStr(Max(0, FCbFuel.ItemIndex)));
  if Cc > 0 then
    FDb.SetSetting('engine_cc', IntToStr(Cc))
  else
    FDb.SetSetting('engine_cc', '');
  FDb.SetSetting('fuel_corr', IntToStr(Corr));
  if Cc > 0 then
    FEdEngineCc.Text := IntToStr(Cc);
  FEdFuelCorr.Text := IntToStr(Corr);
  if FObd <> nil then
  begin
    // korekta działa od razu; zmiana pojemności – od następnego połączenia
    FObd.FuelFactor := Corr / 100;
    if (FObd.FuelMethod = fmMap) and (Cc > 0) then
      FObd.EngineCc := Cc;
  end;
  FDb.SetSetting('gears', IntToStr(Max(0, FCbGears.ItemIndex) + 4));
  FGear.GearCount := Max(0, FCbGears.ItemIndex) + 4;
  UpdateGearLearnLabel;
  FDb.SetSetting('driver', Trim(FEdDriver.Text));
  FDb.SetSetting('ev_start', DateToIso(FDeEvStart.Date));
  FDb.SetSetting('odo_start', IntToStr(ParseIntDef(FEdOdoStart.Text, 0)));
  if OcDate > 0 then
    FDb.SetSetting('oc_date', DateToIso(OcDate))
  else
    FDb.SetSetting('oc_date', '');
  if InspDate > 0 then
    FDb.SetSetting('insp_date', DateToIso(InspDate))
  else
    FDb.SetSetting('insp_date', '');
  FDb.SetSetting('oil_km', IntToStr(ParseIntDef(FEdOilKm.Text, 0)));
  if FCbAdapter.ItemIndex >= 0 then
    FDb.SetSetting('adapter', FCbAdapter.Items[FCbAdapter.ItemIndex]);
  FEdPlate.Text := UpperCase(Trim(FEdPlate.Text));
  if not FTripActive then
    FEdStartOdo.Text := IntToStr(FDb.LastOdometer);
  RefreshReminders;
  ShowMsg('Zapisano ustawienia.');
end;

procedure TFormMain.RefreshAdaptersClick(Sender: TObject);
begin
  RefreshAdapters(True);
end;

procedure TFormMain.RefreshAdapters(AShowErrors: Boolean);
var
  List: TBluetoothDeviceList;
  I: Integer;
  Saved, N: string;
begin
  Saved := FDb.GetSetting('adapter');
  FCbAdapter.Items.Clear;
  try
    List := TBluetoothManager.Current.GetPairedDevices;
    if List <> nil then
      for I := 0 to List.Count - 1 do
        FCbAdapter.Items.Add(List[I].DeviceName);
  except
    on E: Exception do
      if AShowErrors then
        ShowMsg('Nie można odczytać urządzeń Bluetooth. Czy Bluetooth jest włączony?' + sLineBreak + E.Message);
  end;
  if (Saved <> '') and (FCbAdapter.Items.IndexOf(Saved) < 0) then
    FCbAdapter.Items.Add(Saved);
  FCbAdapter.ItemIndex := FCbAdapter.Items.IndexOf(Saved);
  if FCbAdapter.ItemIndex < 0 then
    for I := 0 to FCbAdapter.Items.Count - 1 do
    begin
      N := UpperCase(FCbAdapter.Items[I]);
      if N.Contains('OBD') or N.Contains('ELM') or N.Contains('VLINK') or N.Contains('V-LINK') then
      begin
        FCbAdapter.ItemIndex := I;
        Break;
      end;
    end;
  if AShowErrors and (FCbAdapter.Items.Count = 0) then
    ShowMsg('Brak sparowanych urządzeń. Sparuj adapter OBD w ustawieniach Bluetooth telefonu.');
end;

end.
