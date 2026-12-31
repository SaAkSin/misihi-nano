{ Uses the folder build/modules/Picture. scripts/build.sh has to make it first. }
unit ModulesTest;

interface

uses
  SysUtils, Classes, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Modules;

type
  TModulesTest = class(TTestCase)
  private
    FFolder: string;
    FModules: TDeployedModules;
    { What a deployment puts there: the module Picture with these names and settings }
    procedure Deploy(const Json: string; const Names: array of string);
    procedure Refused(const Json, Reason: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestCallsByName;
    procedure TestSettingsOfTheDiagram;
    procedure TestOnlyWhatItMayCall;
    procedure TestNothingWasDeployed;
    procedure TestBadFiles;
  end;

implementation

procedure TModulesTest.SetUp;
begin
  FFolder := GetTempDir(False) + Format('misihi-modules-%d/', [GetProcessID]);
  ForceDirectories(FFolder);
end;

procedure TModulesTest.TearDown;
var
  Name: string;
begin
  FreeAndNil(FModules);
  for Name in ['one', 'two'] do
  begin
    DeleteFile(FFolder + Name + '/module.json');
    DeleteFile(FFolder + Name + '/Picture');
    DeleteFile(FFolder + Name + '/Picture.img');
    RemoveDir(FFolder + Name);
  end;
  DeleteFile(FFolder + 'modules.json');
  RemoveDir(FFolder);
end;

procedure TModulesTest.Deploy(const Json: string; const Names: array of string);
const
  Files: array[0..2] of string = ('module.json', 'Picture', 'Picture.img');
var
  Name, F: string;
begin
  SaveBytes(FFolder + 'modules.json', '{"version": 1, "modules": {' + Json + '}}');
  for Name in Names do
  begin
    ForceDirectories(FFolder + Name);
    for F in Files do
      if FileExists('build/modules/Picture/' + F) then
        SaveBytes(FFolder + Name + '/' + F, LoadBytes('build/modules/Picture/' + F));
  end;
  FreeAndNil(FModules);
  FModules := TDeployedModules.Create(FFolder);
end;

procedure TModulesTest.TestCallsByName;
var
  Names: TStringList;
begin
  Deploy('"one": {"warm": 1}, "two": {"warm": 1}', ['one', 'two']);
  Names := TStringList.Create;
  try
    FModules.GetNames(Names);
    CheckEquals('one,two', Names.CommaText);
  finally
    Names.Free;
  end;
  CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'));
  Check(FModules.Pool('one') = FModules.Pool('one'), 'the same machines');
  FModules.Start;
  CheckEquals('hello', FModules.Pool('two').Call('echo', 'hello'));
end;

procedure TModulesTest.TestSettingsOfTheDiagram;
begin
  Deploy('"one": {"memory": 128, "timeout": 20000, "warm": 2, "max": 3, "accelerator": ""}', ['one']);
  CheckEquals(2, FModules.Pool('one').Status.Idle);
  Deploy('"one": {"accelerator": "auto"}', ['one']);
  CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'), 'wherever it runs');
end;

procedure TModulesTest.TestOnlyWhatItMayCall;
begin
  { The second one is there, but not for this program. }
  Deploy('"one": {}', ['one', 'two']);
  try
    FModules.Pool('two');
    Fail('It may not call that.');
  except
    on E: EModule do Check(Pos('no module two', E.Message) > 0, E.Message);
  end;
end;

procedure TModulesTest.TestNothingWasDeployed;
begin
  FModules := TDeployedModules.Create(FFolder + 'nowhere');
  FModules.Start;
  try
    FModules.Pool('one');
    Fail('There is none.');
  except
    on E: EModule do Check(Pos('no module one', E.Message) > 0, E.Message);
  end;
end;

procedure TModulesTest.Refused(const Json, Reason: string);
begin
  SaveBytes(FFolder + 'modules.json', Json);
  try
    FModules := TDeployedModules.Create(FFolder);
    Fail('It took ' + Json);
  except
    on E: EModule do Check(Pos(Reason, E.Message) > 0, E.Message);
  end;
end;

procedure TModulesTest.TestBadFiles;
begin
  Refused('{', 'cannot be read');
  Refused('[]', 'has no modules');
  Refused('{"version": 1}', 'has no modules');
  Refused('{"version": 2, "modules": {}}', 'does not know');
  Refused('{"version": 1, "modules": {"../one": {}}}', 'no name of a module');
end;

initialization
  RegisterTest('Feature', TModulesTest.Suite);
end.
