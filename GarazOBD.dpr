program GarazOBD;
uses
  System.StartUpCopy,
  FMX.Forms,
  FMX.Types,
  uMain in 'uMain.pas' {FormMain},
  uCommon in 'uCommon.pas',
  uDb in 'uDb.pas',
  uObd in 'uObd.pas',
  uReport in 'uReport.pas',
  uGear in 'uGear.pas';
{$R *.res}
begin
  Application.Initialize;
  Application.FormFactor.Orientations := [TFormOrientation.Portrait];
  Application.CreateForm(TFormMain, FormMain);
  Application.Run;
end.
