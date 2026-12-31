{ Uses the folder build/modules/Picture. scripts/build.sh has to make it first. }
unit PoolTest;

interface

uses
  SysUtils, Classes, Process, BaseUnix, TestFramework, Misihi.Image, Misihi.Machine,
  Misihi.Settings, Misihi.Pool;

type
  { Calls again and again, or once }
  TCaller = class(TThread)
  private
    FPool: TModulePool;
    FName, FData: string;
    FTimes: Integer;
  protected
    procedure Execute; override;
  public
    Answers: Integer;
    Error: string;
    { Times = 0: until Terminate }
    constructor Create(Pool: TModulePool; const Name, Data: string; Times: Integer);
  end;

  TPoolTest = class(TTestCase)
  private
    FFolder: string;
    FPool: TModulePool;
    { A folder of the module Picture with all of its functions }
    procedure Module(const Version, More: string);
    { Until there are so many machines, for at most 5 seconds }
    procedure Await(Idle, Busy: Integer);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestReadyBeforeTheFirstCall;
    procedure TestOnlyFunctionsOfTheModule;
    procedure TestGrowsAndShrinks;
    procedure TestWaitsForAMachine;
    procedure TestBusyWhenNothingIsFree;
    procedure TestReplacesEndedMachines;
    procedure TestReplacesAMachineThatWasKilled;
    procedure TestReplacesAfterCalls;
    procedure TestOneCallForEachMachine;
    procedure TestManyThreads;
    procedure TestNewVersionWithoutALostCall;
    procedure TestRunningCallEndsOnTheOldVersion;
    procedure TestBadVersionChangesNothing;
    procedure TestFolderMayChange;
    procedure TestOtherSettings;
    procedure TestLeavesNothing;
  end;

implementation

function Bytes(const FileName: string): RawByteString;
begin
  Result := '';
  if FileExists('build/modules/Picture/' + FileName) then
    Result := LoadBytes('build/modules/Picture/' + FileName);
end;

{ How many files or processes of this program's machines there are }
function Leftovers: Integer;
var
  Found: TSearchRec;
begin
  Result := 0;
  if FindFirst(GetTempDir(False) + Format('misihi-*%d-*', [GetProcessID]), faDirectory, Found) = 0 then
    repeat
      Inc(Result);
    until FindNext(Found) <> 0;
  FindClose(Found);
end;

{ TCaller }

constructor TCaller.Create(Pool: TModulePool; const Name, Data: string; Times: Integer);
begin
  FPool := Pool;
  FName := Name;
  FData := Data;
  FTimes := Times;
  inherited Create(False);
end;

procedure TCaller.Execute;
var
  Data: string;
begin
  try
    while not Terminated and ((FTimes = 0) or (Answers < FTimes)) do
    begin
      Data := FData + IntToStr(Answers);
      if FPool.Call(FName, Data) <> Data then
        raise Exception.Create('It was the answer to another call.');
      Inc(Answers);
    end;
  except
    on E: Exception do
      Error := E.ClassName + ': ' + E.Message;
  end;
end;

{ TPoolTest }

procedure TPoolTest.SetUp;
begin
  if not FileExists('build/modules/Picture/module.json') then
    raise Exception.Create('Run scripts/build.sh first.');
  FFolder := GetTempDir(False) + 'pool-test-' + IntToStr(GetProcessID);
  CreateDir(FFolder);
end;

procedure TPoolTest.TearDown;
begin
  FreeAndNil(FPool);
  DeleteFile(FFolder + '/module.json');
  DeleteFile(FFolder + '/x');
  DeleteFile(FFolder + '/a');
  RemoveDir(FFolder);
end;

procedure TPoolTest.Module(const Version, More: string);
begin
  SaveBytes(FFolder + '/x', Bytes('Picture'));
  SaveBytes(FFolder + '/a', Bytes('Picture.img'));
  SaveBytes(FFolder + '/module.json', Format('{"name":"test","version":"%s",' +
    '"files":{"x86_64":"x","aarch64":"a"},"functions":["echo","about","hang","fail","nil"]%s}',
    [Version, More]));
end;

procedure TPoolTest.Await(Idle, Busy: Integer);
var
  Limit: QWord;
  Status: TPoolStatus;
begin
  Limit := GetTickCount64 + 5000;
  repeat
    Status := FPool.Status;
    if (Status.Idle = Idle) and (Status.Busy = Busy) then Exit;
    Sleep(5);
  until GetTickCount64 > Limit;
  Fail(Format('%d idle and %d busy, not %d and %d. %s',
    [Status.Idle, Status.Busy, Idle, Busy, Status.Error]));
end;

procedure TPoolTest.TestReadyBeforeTheFirstCall;
begin
  FPool := TModulePool.Create('build/modules/Picture', '{"warm":2}');
  CheckEquals('0.1.0', FPool.Status.Version);
  CheckEquals(2, FPool.Status.Idle);
  CheckEquals('hello', FPool.Call('echo', 'hello'));
  CheckEquals(2, FPool.Status.Idle);
end;

procedure TPoolTest.TestOnlyFunctionsOfTheModule;
begin
  { The module has hang, but module.json does not name it. }
  FPool := TModulePool.Create('build/modules/Picture');
  try
    FPool.Call('hang');
    Fail('There was no exception.');
  except
    on E: EModuleFailed do
      CheckTrue(Pos('no function hang', E.Message) > 0, E.Message);
  end;
end;

procedure TPoolTest.TestGrowsAndShrinks;
var
  Callers: array[1..3] of TCaller;
  I: Integer;
begin
  Module('1', ',"warm":1,"max":3,"timeout":1500');
  FPool := TModulePool.Create(FFolder);
  for I := 1 to 3 do
    Callers[I] := TCaller.Create(FPool, 'hang', '', 1);
  Await(0, 3);
  for I := 1 to 3 do
  begin
    Callers[I].WaitFor;
    CheckTrue(Pos('EModuleTimeout', Callers[I].Error) = 1, Callers[I].Error);
    Callers[I].Free;
  end;
  Await(1, 0);
  for I := 1 to 3 do
    Callers[I] := TCaller.Create(FPool, 'echo', '', 300);
  for I := 1 to 3 do
  begin
    Callers[I].WaitFor;
    CheckEquals('', Callers[I].Error);
    Callers[I].Free;
  end;
  FPool.Linger := 0;
  Await(1, 0);
end;

procedure TPoolTest.TestWaitsForAMachine;
var
  First, Second: TCaller;
begin
  Module('1', ',"warm":1,"max":1,"timeout":800');
  FPool := TModulePool.Create(FFolder);
  First := TCaller.Create(FPool, 'hang', '', 1);
  Await(0, 1);
  Sleep(400);
  Second := TCaller.Create(FPool, 'echo', 'second', 1);
  First.WaitFor;
  Second.WaitFor;
  CheckEquals('', Second.Error);
  First.Free;
  Second.Free;
end;

procedure TPoolTest.TestBusyWhenNothingIsFree;
var
  First, Second: TCaller;
  Errors: string;
begin
  Module('1', ',"warm":1,"max":1,"timeout":400');
  FPool := TModulePool.Create(FFolder);
  { Their time ends together, and only one gets the machine. }
  First := TCaller.Create(FPool, 'hang', '', 1);
  Second := TCaller.Create(FPool, 'hang', '', 1);
  First.WaitFor;
  Second.WaitFor;
  Errors := First.Error + ' ' + Second.Error;
  First.Free;
  Second.Free;
  CheckTrue(Pos('EModuleBusy', Errors) > 0, Errors);
  CheckTrue(Pos('EModuleTimeout', Errors) > 0, Errors);
  CheckEquals('yes', FPool.Call('echo', 'yes'));
end;

procedure TPoolTest.TestReplacesEndedMachines;
var
  I: Integer;
begin
  Module('1', ',"warm":2,"max":2');
  FPool := TModulePool.Create(FFolder);
  for I := 1 to 3 do
  begin
    try
      FPool.Call('nil');
      Fail('It has answered.');
    except
      on E: EModuleGone do
        CheckTrue(Pos('misihi: fault', E.Message) > 0, E.Message);
    end;
    CheckEquals('yes', FPool.Call('echo', 'yes'));
  end;
  Await(2, 0);
end;

{ Somebody ends QEMU while it waits. }
procedure TPoolTest.TestReplacesAMachineThatWasKilled;
var
  Text: string;
begin
  Module('1', ',"warm":1,"max":1');
  FPool := TModulePool.Create(FFolder);
  CheckTrue(RunCommand('pgrep', ['-P', IntToStr(GetProcessID), 'qemu'], Text), 'pgrep');
  CheckEquals(0, FpKill(StrToInt(Trim(Text)), SIGKILL));
  Sleep(50);
  CheckEquals('yes', FPool.Call('echo', 'yes'));
end;

procedure TPoolTest.TestReplacesAfterCalls;
var
  Before, After: string;
  I: Integer;

  function Machine: string;
  begin
    if not RunCommand('pgrep', ['-P', IntToStr(GetProcessID), 'qemu'], Result) then
      Result := '';
  end;

begin
  Module('1', ',"warm":1,"max":1,"calls":3');
  FPool := TModulePool.Create(FFolder);
  Before := Machine;
  FPool.Call('echo');
  FPool.Call('echo');
  CheckEquals(Before, Machine);
  FPool.Call('echo');
  Await(1, 0);
  After := Machine;
  CheckTrue((After <> '') and (After <> Before), 'It is the same machine.');
  for I := 1 to 20 do
    CheckEquals('yes', FPool.Call('echo', 'yes'));
end;

procedure TPoolTest.TestOneCallForEachMachine;
var
  First, Second: string;

  function Machines: string;
  begin
    if not RunCommand('pgrep', ['-P', IntToStr(GetProcessID), 'qemu'], Result) then
      Result := '';
  end;

begin
  Module('1', ',"warm":2,"max":2,"calls":1,"check":"echo"');
  FPool := TModulePool.Create(FFolder);
  First := Machines;
  CheckEquals('yes', FPool.Call('echo', 'yes'));
  Await(2, 0);
  Second := Machines;
  CheckTrue(Second <> First, 'The used machine is still there.');
  { Those that nobody has called wait, and are not replaced. }
  Sleep(1500);
  CheckEquals(Second, Machines);
end;

procedure TPoolTest.TestManyThreads;
var
  Callers: array[1..16] of TCaller;
  I: Integer;
begin
  Module('1', ',"warm":2,"max":3,"calls":60');
  FPool := TModulePool.Create(FFolder);
  for I := 1 to High(Callers) do
    Callers[I] := TCaller.Create(FPool, 'echo', Format('caller %d ', [I]), 50);
  for I := 1 to High(Callers) do
  begin
    Callers[I].WaitFor;
    CheckEquals('', Callers[I].Error);
    CheckEquals(50, Callers[I].Answers);
    Callers[I].Free;
  end;
  CheckEquals(0, FPool.Status.Waiting);
end;

procedure TPoolTest.TestNewVersionWithoutALostCall;
var
  Callers: array[1..4] of TCaller;
  I, Before: Integer;
begin
  Module('1', ',"warm":2,"max":2');
  FPool := TModulePool.Create(FFolder);
  for I := 1 to High(Callers) do
    Callers[I] := TCaller.Create(FPool, 'echo', 'x', 0);
  for I := 2 to 6 do
  begin
    Module(IntToStr(I), ',"warm":2,"max":2');
    FPool.HotSwap(FFolder);
    CheckEquals(IntToStr(I), FPool.Status.Version);
    Before := Callers[1].Answers;
    Sleep(100);
    CheckTrue(Callers[1].Answers > Before, 'The calls stand still.');
  end;
  for I := 1 to High(Callers) do
  begin
    Callers[I].Terminate;
    Callers[I].WaitFor;
    CheckEquals('', Callers[I].Error);
    Callers[I].Free;
  end;
end;

procedure TPoolTest.TestRunningCallEndsOnTheOldVersion;
var
  Old: TCaller;
begin
  Module('1', ',"warm":1,"max":1,"timeout":1500');
  FPool := TModulePool.Create(FFolder);
  Old := TCaller.Create(FPool, 'hang', '', 1);
  Await(0, 1);
  Module('2', ',"warm":1,"max":1');
  FPool.HotSwap(FFolder);
  { The old machine still works, and does not count for the new version. }
  CheckFalse(Old.Finished);
  Await(1, 0);
  CheckEquals('yes', FPool.Call('echo', 'yes'));
  Old.WaitFor;
  CheckTrue(Pos('EModuleTimeout', Old.Error) = 1, Old.Error);
  Old.Free;
  Await(1, 0);
end;

procedure TPoolTest.TestBadVersionChangesNothing;

  procedure Refuse(const What: string);
  var
    Refused: Boolean;
  begin
    Refused := False;
    try
      FPool.HotSwap(FFolder);
    except
      Refused := True;
    end;
    CheckTrue(Refused, What);
    CheckEquals('1', FPool.Status.Version, What);
    CheckEquals('yes', FPool.Call('echo', 'yes'), What);
  end;

begin
  Module('1', '');
  FPool := TModulePool.Create(FFolder);
  Module('2', ',"check":"fail"');
  Refuse('check');
  Module('2', ',"check":"nil"');
  Refuse('fault');
  Module('2', '');
  SaveBytes(FFolder + '/module.json', StringReplace(LoadBytes(FFolder + '/module.json'),
    '"fail"', '"missing"', []));
  Refuse('function');
  Module('2', '');
  SaveBytes(FFolder + '/x', 'no module');
  SaveBytes(FFolder + '/a', 'no module');
  Refuse('file');
  Module('2', ',"unknown":1');
  Refuse('settings');
end;

{ Somebody copies the next version over this one. }
procedure TPoolTest.TestFolderMayChange;
begin
  Module('1', ',"warm":1,"max":1');
  FPool := TModulePool.Create(FFolder);
  SaveBytes(FFolder + '/x', 'half');
  SaveBytes(FFolder + '/a', 'half');
  try
    FPool.Call('nil');
  except
    on E: EModuleGone do ;
  end;
  CheckEquals('yes', FPool.Call('echo', 'yes'));
end;

procedure TPoolTest.TestOtherSettings;
begin
  Module('1', '');
  FPool := TModulePool.Create(FFolder);
  CheckEquals(1, FPool.Status.Idle);
  FPool.HotSwap(FFolder, '{"warm":3,"timeout":200}');
  CheckEquals(3, FPool.Status.Idle);
  try
    FPool.Call('hang');
    Fail('There was an answer.');
  except
    on E: EModuleTimeout do ;
  end;
end;

procedure TPoolTest.TestLeavesNothing;
begin
  CheckEquals(0, Leftovers, 'before');
  Module('1', ',"warm":2');
  FPool := TModulePool.Create(FFolder);
  FPool.Call('echo');
  FPool.HotSwap(FFolder);
  { A copy of the module, and two machines }
  CheckEquals(3, Leftovers);
  FreeAndNil(FPool);
  CheckEquals(0, Leftovers, 'after');
end;

initialization
  RegisterTest(TPoolTest.Suite);
end.
