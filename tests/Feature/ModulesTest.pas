{ Uses the folder build/modules/Picture. scripts/build.sh has to make it first. }
unit ModulesTest;

interface

uses
  BaseUnix, SysUtils, Classes, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Modules;

type
  TModulesTest = class(TTestCase)
  private
    FFolder: string;
    FModules: TDeployedModules;
    { What a deployment puts there: the module Picture with these names and settings }
    procedure Deploy(const Json: string; const Names: array of string);
    { Another folder with the module one, which is not there for the program before Lead }
    procedure Prepare(const Folder, Json, Version: string);
    { The link that the program knows leads there from now on. }
    procedure Lead(const Folder: string);
    function StateIn(const Folder: string): string;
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
    procedure TestSwap;
    procedure TestSwapThatFails;
    procedure TestSwapByItself;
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
  FpUnlink(FFolder + 'misihi');
  for Name in ['a', 'b'] do
  begin
    DeleteFile(FFolder + Name + '/one/module.json');
    DeleteFile(FFolder + Name + '/one/Picture');
    DeleteFile(FFolder + Name + '/one/Picture.img');
    RemoveDir(FFolder + Name + '/one');
    DeleteFile(FFolder + Name + '/state/' + IntToStr(GetProcessID));
    RemoveDir(FFolder + Name + '/state');
    DeleteFile(FFolder + Name + '/modules.json');
    RemoveDir(FFolder + Name);
  end;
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

procedure TModulesTest.Prepare(const Folder, Json, Version: string);
const
  Files: array[0..1] of string = ('Picture', 'Picture.img');
var
  F: string;
begin
  ForceDirectories(FFolder + Folder + '/state');
  ForceDirectories(FFolder + Folder + '/one');
  SaveBytes(FFolder + Folder + '/modules.json', '{"version": 1, "modules": {' + Json + '}}');
  SaveBytes(FFolder + Folder + '/one/module.json', StringReplace(
    LoadBytes('build/modules/Picture/module.json'), '0.1.0', Version, []));
  for F in Files do
    if FileExists('build/modules/Picture/' + F) then
      SaveBytes(FFolder + Folder + '/one/' + F, LoadBytes('build/modules/Picture/' + F));
end;

procedure TModulesTest.Lead(const Folder: string);
begin
  FpUnlink(FFolder + 'next');
  CheckEquals(0, FpSymlink(PChar(Folder), PChar(FFolder + 'next')));
  Check(RenameFile(FFolder + 'next', FFolder + 'misihi'));
end;

function TModulesTest.StateIn(const Folder: string): string;
begin
  Result := FFolder + Folder + '/state/' + IntToStr(GetProcessID);
  if FileExists(Result) then
    Result := Trim(LoadBytes(Result))
  else
    Result := '';
end;

procedure TModulesTest.TestSwap;
begin
  Prepare('a', '"one": {"warm": 1}', '0.1.0');
  Lead('a');
  FModules := TDeployedModules.Create(FFolder + 'misihi');
  CheckEquals('ok', StateIn('a'));
  Check(not FModules.Refresh, 'nothing is new');
  CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'));
  CheckEquals('0.1.0', FModules.Pool('one').Status.Version);
  Prepare('b', '"one": {"warm": 2}', '0.2.0');
  Lead('b');
  { The program itself may have been faster. }
  FModules.Refresh;
  CheckEquals('0.2.0', FModules.Pool('one').Status.Version);
  CheckEquals(2, FModules.Pool('one').Status.Idle, 'the new settings');
  CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'));
  CheckEquals('ok'#10'one 0.2.0', StateIn('b'));
end;

procedure TModulesTest.TestSwapThatFails;
begin
  Prepare('a', '"one": {"warm": 1}', '0.1.0');
  Lead('a');
  FModules := TDeployedModules.Create(FFolder + 'misihi');
  FModules.Pool('one');
  Prepare('b', '"one": {"warm": 1}', '0.2.0');
  SaveBytes(FFolder + 'b/one/module.json', StringReplace(LoadBytes(FFolder + 'b/one/module.json'),
    '"echo"', '"echo", "nothing"', []));
  Lead('b');
  try
    FModules.Refresh;
  except
    on E: EModule do ;
  end;
  CheckEquals('0.1.0', FModules.Pool('one').Status.Version, 'the old one goes on');
  CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'));
  Check(Pos('failed: ', StateIn('b')) = 1, StateIn('b'));
  Check(Pos('no function nothing', StateIn('b')) > 0, StateIn('b'));
  { Back, as a deployment does it }
  Lead('a');
  FModules.Refresh;
  CheckEquals('ok'#10'one 0.1.0', StateIn('a'));
  { A module that the program may call has to stay. }
  SaveBytes(FFolder + 'b/modules.json', '{"version": 1, "modules": {}}');
  Lead('b');
  try
    FModules.Refresh;
  except
    on E: EModule do ;
  end;
  Check(Pos('cannot be taken', StateIn('b')) > 0, StateIn('b'));
  CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'));
end;

procedure TModulesTest.TestSwapByItself;
var
  Limit: QWord;
begin
  Prepare('a', '"one": {"warm": 1}', '0.1.0');
  Lead('a');
  FModules := TDeployedModules.Create(FFolder + 'misihi');
  FModules.Pool('one');
  Prepare('b', '"one": {"warm": 1}', '0.2.0');
  Lead('b');
  Limit := GetTickCount64 + 15000;
  while (StateIn('b') = '') and (GetTickCount64 < Limit) do
    CheckEquals('hello', FModules.Pool('one').Call('echo', 'hello'), 'calls go on');
  CheckEquals('ok'#10'one 0.2.0', StateIn('b'));
  CheckEquals('0.2.0', FModules.Pool('one').Status.Version);
end;

initialization
  RegisterTest('Feature', TModulesTest.Suite);
end.
