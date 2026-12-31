{ Both sides are in this program, and speak through 127.0.0.1. Uses the folder
  build/modules/Picture. scripts/build.sh has to make it first. }
unit RemoteTest;

interface

uses
  BaseUnix, Sockets, SysUtils, Classes, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Pool,
  Misihi.Modules, Misihi.Tls, Misihi.Remote, Misihi.Server;

type
  TRemoteTest = class(TTestCase)
  private
    FFolder, FKey, FOtherKey: string;
    FModules, FOther: TDeployedModules;
    FServer: TModuleServer;
    FRemote: TRemoteModule;
    procedure Serve(Port: Word = 0);
    function Settings(const Module: string = 'one'): TRemoteSettings;
    procedure Connect(const Module: string = 'one'; Timeout: Integer = 20000);
    { Calls, and gives the class and the text of the exception }
    function ErrorOf(const Func: string; const Data: RawByteString = ''): string;
    procedure Expect(const Start, Text: string);
    procedure Refused(const Json, Reason: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestCalls;
    procedure TestLargeData;
    procedure TestManyThreads;
    procedure TestErrorsComeBack;
    procedure TestOnlyWhatItMayCall;
    procedure TestOnlyWithTheKey;
    procedure TestSomethingElseConnects;
    procedure TestOddCalls;
    procedure TestTimeLimit;
    procedure TestServerStartsAgain;
    procedure TestServerEndsBetweenCalls;
    procedure TestServerEndsDuringACall;
    procedure TestCloseLetsCallsEnd;
    procedure TestNobodyIsThere;
    procedure TestByNameLikeALocalOne;
    procedure TestSwapToAnotherServer;
    procedure TestBadSettings;
  end;

implementation

type
  TCaller = class(TThread)
  private
    FRemote: TRemoteModule;
    FFunc: string;
    FCount: Integer;
  protected
    procedure Execute; override;
  public
    Answer, Error: string;
    constructor Create(Remote: TRemoteModule; const Func: string; Count: Integer);
  end;

  { Starts a server on a port after a while }
  TLateServer = class(TThread)
  private
    FTest: TRemoteTest;
    FPort: Word;
  protected
    procedure Execute; override;
  end;

constructor TCaller.Create(Remote: TRemoteModule; const Func: string; Count: Integer);
begin
  FRemote := Remote;
  FFunc := Func;
  FCount := Count;
  inherited Create(False);
end;

procedure TCaller.Execute;
var
  I: Integer;
  Data: string;
begin
  try
    for I := 1 to FCount do
    begin
      Data := Format('%p %d', [Pointer(Self), I]);
      Answer := FRemote.Call(FFunc, Data);
      if (FFunc = 'echo') and (Answer <> Data) then
        raise Exception.Create('It got ' + Answer);
    end;
  except
    on E: Exception do Error := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TLateServer.Execute;
begin
  Sleep(1000);
  FTest.Serve(FPort);
end;

procedure TRemoteTest.SetUp;
var
  F: string;
begin
  FFolder := GetTempDir(False) + Format('misihi-remote-%d/', [GetProcessID]);
  ForceDirectories(FFolder + 'one');
  ForceDirectories(FFolder + 'app');
  ForceDirectories(FFolder + 'app2');
  for F in ['Picture', 'Picture.img'] do
    if FileExists('build/modules/Picture/' + F) then
      SaveBytes(FFolder + 'one/' + F, LoadBytes('build/modules/Picture/' + F));
  SaveBytes(FFolder + 'one/module.json', StringReplace(LoadBytes('build/modules/Picture/module.json'),
    '"echo"', '"echo", "fail", "nil", "hang"', []));
  SaveBytes(FFolder + 'modules.json', '{"version": 1, "modules": {"one": {"timeout": 5000}, "two": {}}}');
  FKey := NewKey;
  FOtherKey := NewKey;
  FModules := TDeployedModules.Create(FFolder);
end;

procedure TRemoteTest.TearDown;
var
  F: string;
begin
  FreeAndNil(FOther);
  FreeAndNil(FRemote);
  FreeAndNil(FServer);
  FreeAndNil(FModules);
  FpUnlink(FFolder + 'link');
  for F in ['app', 'app2'] do
  begin
    DeleteFile(FFolder + F + '/modules.json');
    DeleteFile(FFolder + F + '/keys.json');
    RemoveDir(FFolder + F);
  end;
  for F in ['module.json', 'Picture', 'Picture.img'] do
    DeleteFile(FFolder + 'one/' + F);
  RemoveDir(FFolder + 'one');
  DeleteFile(FFolder + 'modules.json');
  RemoveDir(FFolder);
end;

procedure TRemoteTest.Serve(Port: Word);
begin
  FServer := TModuleServer.Create(FModules, Format('{"listen": "127.0.0.1", "port": %d, "clients": ' +
    '{"shop": {"key": "%s", "modules": ["one"]}, "other": {"key": "%s", "modules": []}}}',
    [Port, FKey, FOtherKey]));
end;

function TRemoteTest.Settings(const Module: string): TRemoteSettings;
begin
  Result.Address := '127.0.0.1:' + IntToStr(FServer.Port);
  Result.Client := 'shop';
  Result.Key := KeyOf(FKey);
  Result.Module := Module;
  Result.Timeout := 20000;
end;

procedure TRemoteTest.Connect(const Module: string; Timeout: Integer);
var
  Values: TRemoteSettings;
begin
  if FServer = nil then
    Serve;
  Values := Settings(Module);
  Values.Timeout := Timeout;
  FreeAndNil(FRemote);
  FRemote := TRemoteModule.Create(Values);
end;

function TRemoteTest.ErrorOf(const Func: string; const Data: RawByteString): string;
begin
  Result := '';
  try
    FRemote.Call(Func, Data);
  except
    on E: Exception do Result := E.ClassName + ': ' + E.Message;
  end;
end;

procedure TRemoteTest.Expect(const Start, Text: string);
begin
  Check(Pos(Start, Text) = 1, Format('%s, and not "%s"', [Start, Text]));
end;

procedure TRemoteTest.TestCalls;
var
  I: Integer;
begin
  Connect;
  CheckEquals('', FRemote.Call('echo'));
  for I := 1 to 50 do
    CheckEquals('hello ' + IntToStr(I), FRemote.Call('echo', 'hello ' + IntToStr(I)));
  CheckEquals(FModules.Pool('one').Call('about'), FRemote.Call('about'));
end;

procedure TRemoteTest.TestLargeData;
var
  Data: RawByteString;
  I: Integer;
begin
  Connect;
  SetLength(Data, 20 * 1024 * 1024 + 7);
  for I := 1 to Length(Data) do
    Data[I] := AnsiChar((I * 31 + I shr 9) and $FF);
  Check(FRemote.Call('echo', Data) = Data);
  SetLength(Data, MaxMessage);
  Expect('EModule: The data for the module is too large', ErrorOf('echo', Data));
end;

procedure TRemoteTest.TestManyThreads;
var
  Callers: array[1..12] of TCaller;
  I: Integer;
begin
  Connect;
  for I := 1 to High(Callers) do
    Callers[I] := TCaller.Create(FRemote, 'echo', 40);
  for I := 1 to High(Callers) do
    Callers[I].WaitFor;
  for I := 1 to High(Callers) do
  begin
    CheckEquals('', Callers[I].Error);
    Callers[I].Free;
  end;
  CheckEquals(0, FServer.Working);
end;

procedure TRemoteTest.TestErrorsComeBack;
begin
  Connect;
  Expect('EModuleFailed: ', ErrorOf('fail', 'why'));
  Expect('EModuleFailed: The module picture 0.1.0 has no function nothing', ErrorOf('nothing'));
  Expect('EModuleGone: The module has ended', ErrorOf('nil'));
  CheckEquals('hello', FRemote.Call('echo', 'hello'), 'the next machine');
end;

procedure TRemoteTest.TestOnlyWhatItMayCall;
var
  Values: TRemoteSettings;
begin
  { It is there, but not for this program. }
  Connect('two');
  Expect('EModule: shop may not call a module two here', ErrorOf('echo'));
  Connect('three');
  Expect('EModule: shop may not call a module three here', ErrorOf('echo'));
  Values := Settings;
  Values.Client := 'other';
  Values.Key := KeyOf(FOtherKey);
  FRemote.Change(Values);
  Expect('EModule: other may not call a module one here', ErrorOf('echo'));
end;

procedure TRemoteTest.TestOnlyWithTheKey;
var
  Values: TRemoteSettings;
begin
  Connect;
  Values := Settings;
  Values.Key := KeyOf(NewKey);
  FRemote.Change(Values);
  Expect('EModuleAway: ', ErrorOf('echo'));
  Values := Settings;
  Values.Client := 'nobody';
  FRemote.Change(Values);
  Expect('EModuleAway: ', ErrorOf('echo'));
  { The key of one is none for another. }
  Values.Client := 'other';
  FRemote.Change(Values);
  Expect('EModuleAway: ', ErrorOf('echo'));
  FRemote.Change(Settings);
  CheckEquals('hello', FRemote.Call('echo', 'hello'));
end;

procedure TRemoteTest.TestSomethingElseConnects;
var
  Address: TInetSockAddr;
  Sockets_: array[1..70] of Integer;
  I: Integer;
  Text: RawByteString;
begin
  Connect;
  FillChar(Address, SizeOf(Address), 0);
  Address.sin_family := AF_INET;
  Address.sin_port := htons(FServer.Port);
  Address.sin_addr := StrToNetAddr('127.0.0.1');
  Text := 'GET / HTTP/1.1'#13#10#13#10;
  { Half of them say nothing at all, and there are more than the server keeps. }
  for I := 1 to High(Sockets_) do
  begin
    Sockets_[I] := fpSocket(AF_INET, SOCK_STREAM, 0);
    CheckEquals(0, fpConnect(Sockets_[I], @Address, SizeOf(Address)));
    if Odd(I) then
      fpSend(Sockets_[I], @Text[1], Length(Text), 0);
  end;
  Sleep(500);
  CheckEquals('hello', FRemote.Call('echo', 'hello'));
  for I := 1 to High(Sockets_) do
    FpClose(Sockets_[I]);
end;

{ Somebody with a key, but with another or a broken program }
procedure TRemoteTest.TestOddCalls;

  function Ask(const Call: RawByteString): string;
  var
    Channel: TTlsChannel;
    Data: RawByteString;
    Size: LongWord;
    Limit: QWord;
  begin
    Limit := GetTickCount64 + 5000;
    Channel := TTlsChannel.Connect(Settings.Address, 'shop', KeyOf(FKey), Limit);
    try
      Data := Bytes4(Length(Call)) + Call;
      Channel.Send(@Data[1], Length(Data), Limit);
      Channel.Receive(@Size, 4, Limit);
      SetLength(Data, LEtoN(Size));
      Channel.Receive(@Data[1], Length(Data), Limit);
      CheckEquals(akRefused, Ord(Data[1]));
      Result := Copy(Data, 2, MaxInt);
    finally
      Channel.Free;
    end;
  end;

begin
  Serve;
  Expect('The server only knows calls up to version 2', Ask(#3'something new'));
  Expect('The call cannot be read', Ask(#2));
  Expect('The call cannot be read', Ask(#1));
  Expect('The call cannot be read', Ask(#1#9#9#0#0));
  Expect('The call cannot be read', Ask(#1#9#9#0#0#200'one'));
  Expect('The call cannot be read', Ask(#1#9#9#0#0#3'one'));
end;

procedure TRemoteTest.TestTimeLimit;
var
  Before: QWord;
begin
  Connect('one', 1000);
  Before := GetTickCount64;
  Expect('EModuleTimeout: ', ErrorOf('hang'));
  Check(GetTickCount64 - Before < 2500, 'the limit of the caller also counts there');
  Connect;
  CheckEquals('hello', FRemote.Call('echo', 'hello'));
end;

procedure TRemoteTest.TestServerStartsAgain;
var
  Port: Word;
  Late: TLateServer;
begin
  Connect;
  CheckEquals('hello', FRemote.Call('echo', 'hello'));
  Port := FServer.Port;
  FreeAndNil(FServer);
  Serve(Port);
  CheckEquals('hello', FRemote.Call('echo', 'hello'), 'the old connection is not used');
  FreeAndNil(FServer);
  Late := TLateServer.Create(True);
  Late.FTest := Self;
  Late.FPort := Port;
  Late.Start;
  try
    CheckEquals('hello', FRemote.Call('echo', 'hello'), 'it waits for the server');
  finally
    Late.WaitFor;
    Late.Free;
  end;
end;

{ A server that ends in peace fails no call, because it says which ones it has not started. }
procedure TRemoteTest.TestServerEndsBetweenCalls;
var
  Callers: array[0..3] of TCaller;
  Port: Word;
  I: Integer;
begin
  Connect;
  FRemote.Call('echo', 'hello');
  Port := FServer.Port;
  for I := 0 to High(Callers) do
    Callers[I] := TCaller.Create(FRemote, 'echo', 2000);
  try
    for I := 1 to 6 do
    begin
      Sleep(100 + I * 7);
      FServer.Close(5000);
      FreeAndNil(FServer);
      Serve(Port);
    end;
  finally
    for I := 0 to High(Callers) do
    begin
      Callers[I].WaitFor;
      CheckEquals('', Callers[I].Error);
      Callers[I].Free;
    end;
  end;
end;

procedure TRemoteTest.TestServerEndsDuringACall;
var
  Caller: TCaller;
  Limit: QWord;
begin
  Connect;
  Caller := TCaller.Create(FRemote, 'hang', 1);
  try
    Limit := GetTickCount64 + 5000;
    while (FServer.Working = 0) and (GetTickCount64 < Limit) do
      Sleep(10);
    CheckEquals(1, FServer.Working);
    { The function itself only ends with its time. }
    Limit := GetTickCount64;
    FreeAndNil(FServer);
    Caller.WaitFor;
    Expect('EModuleLost: ', Caller.Error);
  finally
    Caller.Free;
  end;
end;

procedure TRemoteTest.TestCloseLetsCallsEnd;
var
  Caller: TCaller;
  Values: TRemoteSettings;
  Limit: QWord;
begin
  Connect;
  Values := Settings;
  Values.Timeout := 2000;
  FRemote.Change(Values);
  Caller := TCaller.Create(FRemote, 'hang', 1);
  try
    Limit := GetTickCount64 + 5000;
    while (FServer.Working = 0) and (GetTickCount64 < Limit) do
      Sleep(10);
    FServer.Close(10000);
    Caller.WaitFor;
    Expect('EModuleTimeout: ', Caller.Error);
  finally
    Caller.Free;
  end;
end;

procedure TRemoteTest.TestNobodyIsThere;
var
  Values: TRemoteSettings;
begin
  Connect('one', 600);
  Values := Settings;
  Values.Timeout := 600;
  FreeAndNil(FServer);
  Expect('EModuleAway: The module one on 127.0.0.1:', ErrorOf('echo'));
  Values.Address := 'nowhere.invalid:7707';
  FRemote.Change(Values);
  Expect('EModuleAway: ', ErrorOf('echo'));
end;

procedure TRemoteTest.TestByNameLikeALocalOne;
var
  Address: string;
begin
  Serve;
  Address := '127.0.0.1:' + IntToStr(FServer.Port);
  SaveBytes(FFolder + 'app/modules.json', Format('{"version": 1, "modules": {"picture": ' +
    '{"server": "%s", "module": "one", "timeout": 9000}}}', [Address]));
  SaveBytes(FFolder + 'app/keys.json', Format('{"%s": {"client": "shop", "key": "%s"}}', [Address, FKey]));
  FOther := TDeployedModules.Create(FFolder + 'app');
  FOther.Start;
  CheckEquals('hello', FOther.Call('picture', 'echo', 'hello'));
  try
    FOther.Pool('picture');
    Fail('There are no machines here.');
  except
    on E: EModule do Check(Pos('on another computer', E.Message) > 0, E.Message);
  end;
end;

procedure TRemoteTest.TestSwapToAnotherServer;
var
  Address: string;
begin
  Serve;
  Address := '127.0.0.1:' + IntToStr(FServer.Port);
  SaveBytes(FFolder + 'app/modules.json', '{"version": 1, "modules": {"one": {"server": "127.0.0.1:1", "timeout": 500}}}');
  SaveBytes(FFolder + 'app/keys.json', Format('{"127.0.0.1:1": {"client": "shop", "key": "%s"}}', [FKey]));
  SaveBytes(FFolder + 'app2/modules.json', Format('{"version": 1, "modules": {"one": {"server": "%s"}}}', [Address]));
  SaveBytes(FFolder + 'app2/keys.json', Format('{"%s": {"client": "shop", "key": "%s"}}', [Address, FKey]));
  FpSymlink('app', PChar(FFolder + 'link'));
  FOther := TDeployedModules.Create(FFolder + 'link');
  try
    FOther.Call('one', 'echo');
    Fail('Nobody is at port 1.');
  except
    on E: EModuleAway do ;
  end;
  FpUnlink(FFolder + 'link');
  FpSymlink('app2', PChar(FFolder + 'link'));
  { The program itself may have been faster. }
  FOther.Refresh;
  CheckEquals('hello', FOther.Call('one', 'echo', 'hello'));
  { It cannot come here while the program runs. }
  SaveBytes(FFolder + 'app/modules.json', '{"version": 1, "modules": {"one": {}}}');
  FpUnlink(FFolder + 'link');
  FpSymlink('app', PChar(FFolder + 'link'));
  try
    FOther.Refresh;
  except
    on E: EModule do Check(Pos('cannot come from', E.Message) > 0, E.Message);
  end;
  CheckEquals('hello', FOther.Call('one', 'echo', 'hello'));
end;

procedure TRemoteTest.Refused(const Json, Reason: string);
begin
  try
    FServer := TModuleServer.Create(FModules, Json);
    Fail('It took ' + Json);
  except
    on E: ETestFailure do raise;
    on E: Exception do Check(Pos(Reason, E.Message) > 0, E.Message);
  end;
end;

procedure TRemoteTest.TestBadSettings;

  procedure RefusedApp(const Modules, Keys, Reason: string);
  begin
    SaveBytes(FFolder + 'app/modules.json', '{"version": 1, "modules": {"one": ' + Modules + '}}');
    SaveBytes(FFolder + 'app/keys.json', Keys);
    FreeAndNil(FOther);
    FOther := TDeployedModules.Create(FFolder + 'app');
    try
      FOther.Call('one', 'echo');
      Fail('It took ' + Modules + Keys);
    except
      on E: EModule do Check(Pos(Reason, E.Message) > 0, E.Message);
    end;
  end;

begin
  Refused('{', 'no JSON');
  Refused('{}', 'clients is missing');
  Refused('{"clients": {"a": {"key": "12", "modules": []}}}', 'A key has 64 digits');
  Refused('{"clients": {"a": {"key": "' + FKey + '"}}}', 'a has no modules');
  Refused('{"clients": {"a": {"key": "' + FKey + '", "modules": ["three"]}}}', 'which is not here');
  Refused('{"port": 99999, "clients": {}}', 'port is a number');
  Refused('{"ports": 1}', 'ports is unknown');
  RefusedApp('{"server": "a:1", "memory": 128}', '{}', 'has to be a text');
  RefusedApp('{"server": "a:1"}', '{}', 'has no key for a:1');
  RefusedApp('{"server": "a"}', '{"a": {"client": "x", "key": "' + FKey + '"}}', 'no address with a port');
  RefusedApp('{"server": "a:1"}', '{"a:1": {"client": "x", "key": "secret"}}', 'A key has 64 digits');
end;

initialization
  RegisterTest('Feature', TRemoteTest.Suite);
end.
