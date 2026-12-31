unit SettingsTest;

interface

uses
  SysUtils, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Settings;

type
  TSettingsTest = class(TTestCase)
  private
    FFolder: string;
    procedure Write(const Text: string);
    { Says what is wrong }
    function Refused(const Changes: string = ''): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestReadsModule;
    procedure TestChanges;
    procedure TestAccelerator;
    procedure TestMaxIsNotBelowWarm;
    procedure TestRefusesMistakes;
    procedure TestRefusesMistakesInChanges;
    procedure TestFilesStayInTheFolder;
  end;

implementation

const
  Start = '{"name":"picture","version":"1.2.0","functions":["thumbnail","about"],' +
    '"files":{"x86_64":"P","aarch64":"P.img"}';

procedure TSettingsTest.SetUp;
begin
  FFolder := GetTempDir(False) + 'misihi-settings-' + IntToStr(GetProcessID);
  CreateDir(FFolder);
end;

procedure TSettingsTest.TearDown;
begin
  DeleteFile(FFolder + '/module.json');
  RemoveDir(FFolder);
end;

procedure TSettingsTest.Write(const Text: string);
begin
  SaveBytes(FFolder + '/module.json', Text);
end;

function TSettingsTest.Refused(const Changes: string): string;
begin
  Result := '';
  try
    LoadModule(FFolder, Changes);
  except
    on E: EModuleSettings do
      Result := E.Message;
  end;
  CheckTrue(Result <> '', 'It was accepted.');
end;

procedure TSettingsTest.TestReadsModule;
var
  Settings: TModuleSettings;
begin
  Write(Start + ',"check":"about","memory":256,"calls":50}');
  Settings := LoadModule(FFolder);
  CheckEquals('picture', Settings.Name);
  CheckEquals('1.2.0', Settings.Version);
  CheckEquals('about', Settings.Check);
  CheckTrue(Settings.Cpu = HostCpu);
  if HostCpu = mcX64 then
    CheckEquals(FFolder + '/P', Settings.FileName)
  else
    CheckEquals(FFolder + '/P.img', Settings.FileName);
  CheckTrue(Settings.Provides('thumbnail'));
  CheckFalse(Settings.Provides('hang'));
  CheckEquals(256, Settings.Memory);
  CheckEquals(50, Settings.Calls);
  { Nobody said otherwise. }
  CheckEquals(10000, Settings.Timeout);
  CheckEquals(1, Settings.Warm);
  CheckEquals(4, Settings.Max);
end;

procedure TSettingsTest.TestChanges;
var
  Settings: TModuleSettings;
begin
  Write(Start + ',"memory":256,"warm":1}');
  Settings := LoadModule(FFolder, '{"memory":64,"timeout":500,"warm":2,"max":3,"calls":7}');
  CheckEquals(64, Settings.Memory);
  CheckEquals(500, Settings.Timeout);
  CheckEquals(2, Settings.Warm);
  CheckEquals(3, Settings.Max);
  CheckEquals(7, Settings.Calls);
end;

procedure TSettingsTest.TestAccelerator;
begin
  if GetEnvironmentVariable('MISIHI_ACCELERATOR') = '' then
  begin
    Write(Start + '}');
    CheckEquals('auto', LoadModule(FFolder).Accelerator);
  end;
  Write(Start + ',"accelerator":"kvm"}');
  CheckEquals('kvm', LoadModule(FFolder).Accelerator);
  { Emulation }
  CheckEquals('', LoadModule(FFolder, '{"accelerator":""}').Accelerator);
end;

procedure TSettingsTest.TestMaxIsNotBelowWarm;
begin
  Write(Start + ',"max":2}');
  CheckEquals(6, LoadModule(FFolder, '{"warm":6}').Max);
end;

procedure TSettingsTest.TestRefusesMistakes;
begin
  CheckTrue(Pos('There is no', Refused) = 1);
  Write('{"name":');
  CheckTrue(Pos('cannot be read', Refused) > 0);
  Write('[]');
  CheckTrue(Pos('object', Refused) > 0);
  Write('{"name":"picture"}');
  CheckTrue(Pos('needs', Refused) > 0);
  Write(Start + ',"memroy":64}');
  CheckTrue(Pos('memroy is unknown', Refused) > 0);
  Write(Start + ',"memory":"64"}');
  CheckTrue(Pos('memory has to be a number', Refused) > 0);
  Write(Start + ',"warm":-1}');
  CheckTrue(Pos('warm has to be', Refused) > 0);
end;

procedure TSettingsTest.TestRefusesMistakesInChanges;
begin
  Write(Start + '}');
  CheckTrue(Pos('files cannot be set', Refused('{"files":{}}')) > 0);
  CheckTrue(Pos('timeout has to be', Refused('{"timeout":0}')) > 0);
  CheckTrue(Pos('accelerator is', Refused('{"accelerator":"tcg,x=y"}')) > 0);
end;

procedure TSettingsTest.TestFilesStayInTheFolder;
begin
  Write('{"name":"p","version":"1","functions":["a"],"files":{"x86_64":"../secret"}}');
  CheckTrue(Pos('no name of a file', Refused) > 0);
end;

initialization
  RegisterTest(TSettingsTest.Suite);
end.
