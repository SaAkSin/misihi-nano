{ The module Upload in its machine, and what a function says while it runs }
unit UploadTest;

interface

uses
  SysUtils, Classes, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Pool, Misihi.Settings;

type
  TUploadTest = class(TTestCase)
  private
    FPool: TModulePool;
    FSaid: string;
    FCount, FLast: Integer;
    procedure Said(Percent: Integer);
    procedure Interrupted(Percent: Integer);
    function NoPart(Offset: Int64; Count: Integer): RawByteString;
    function ShortPart(Offset: Int64; Count: Integer): RawByteString;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestInspects;
    procedure TestSameOnBothProcessors;
    procedure TestProgress;
    procedure TestNobodyAsksForProgress;
    procedure TestOldModuleWithoutProgress;
    procedure TestExceptionInProgressEndsTheCall;
    procedure TestNothingStaysForTheNextFile;
    procedure TestLargeFile;
    procedure TestProgressFromAnotherComputer;
    procedure TestFileOfAnySize;
    procedure TestSourceThatEnds;
    procedure TestSourceThatNobodyReads;
  end;

{ What inspect takes }
function UploadRequest(const Name: string; const Data: RawByteString): RawByteString;

implementation

uses
  BaseUnix, UploadChecks, UploadChecksTest, Misihi.Modules, Misihi.Server, Misihi.Remote, Misihi.Tls;

function UploadRequest(const Name: string; const Data: RawByteString): RawByteString;
begin
  Result := AnsiChar(Length(Name) and $FF) + AnsiChar(Length(Name) shr 8) + Name + Data;
end;

procedure TUploadTest.SetUp;
begin
  FPool := TModulePool.Create('build/modules/Upload');
  FCount := 0;
  FLast := -1;
end;

procedure TUploadTest.TearDown;
begin
  FreeAndNil(FPool);
end;

procedure TUploadTest.Said(Percent: Integer);
begin
  if Percent <= FLast then
    FSaid := 'It went back.';
  FLast := Percent;
  Inc(FCount);
end;

procedure TUploadTest.Interrupted(Percent: Integer);
begin
  raise EAbort.Create('enough');
end;

function TUploadTest.NoPart(Offset: Int64; Count: Integer): RawByteString;
begin
  raise EReadError.Create('The disk is gone.');
end;

function TUploadTest.ShortPart(Offset: Int64; Count: Integer): RawByteString;
begin
  Result := 'x';
end;

procedure TUploadTest.TestInspects;
var
  Data: RawByteString;
begin
  Data := MakePicture('png');
  CheckEquals(CheckUpload('가.png', Data), FPool.Call('inspect', UploadRequest('가.png', Data)));
  Data := Data + '<?php';
  Check(Pos('"hidden_data"', FPool.Call('inspect', UploadRequest('a.png', Data))) > 0);
end;

procedure TUploadTest.TestSameOnBothProcessors;
var
  Machine: TMachine;
  Data: RawByteString;
begin
  if not FileExists('build/aarch64/Upload.img') or (GetEnvironmentVariable('MISIHI_CPUS') = 'x86_64') then
    Exit;
  Data := UploadRequest('a.jpg', MakePicture('jpg'));
  Machine := TMachine.Create('build/aarch64/Upload.img', 384);
  try
    CheckEquals(FPool.Call('inspect', Data), Machine.Call('inspect', Data));
  finally
    Machine.Free;
  end;
end;

procedure TUploadTest.TestProgress;
begin
  FPool.Call('inspect', UploadRequest('a.txt', StringOfChar('a', 8000000)), 0, Said);
  CheckEquals('', FSaid);
  CheckEquals(100, FLast);
  Check(FCount > 50, IntToStr(FCount));
end;

procedure TUploadTest.TestNobodyAsksForProgress;
var
  Machine: TMachine;
  Data: RawByteString;
begin
  Data := UploadRequest('a.txt', StringOfChar('a', 300000));
  Machine := TMachine.Create('build/x86_64/Upload', 384);
  try
    Check(Pos('"ok" : true', Machine.Call('inspect', Data, 20000)) > 0);
    CheckEquals(1, Machine.Calls);
    Machine.Call('inspect', Data, 20000, Said);
    Check(FCount > 0);
    { The module still sends it. It gets lost. }
    FCount := 0;
    Check(Pos('"ok" : true', Machine.Call('inspect', Data, 20000)) > 0);
    CheckEquals(0, FCount);
    CheckEquals(3, Machine.Calls);
  finally
    Machine.Free;
  end;
end;

procedure TUploadTest.TestOldModuleWithoutProgress;
var
  Machine: TMachine;
begin
  { Its functions say nothing, as those of older modules }
  Machine := TMachine.Create('build/x86_64/Picture');
  try
    CheckEquals('hello', Machine.Call('echo', 'hello', 10000, Said));
    CheckEquals(0, FCount);
  finally
    Machine.Free;
  end;
end;

procedure TUploadTest.TestExceptionInProgressEndsTheCall;
begin
  try
    FPool.Call('inspect', UploadRequest('a.txt', StringOfChar('a', 8000000)), 0, Interrupted);
    Fail('It went on.');
  except
    on EAbort do ;
  end;
  Check(Pos('"ok" : true', FPool.Call('inspect', UploadRequest('a.txt', 'next'))) > 0);
end;

{ Files of several customers go through the pool. Each one gets a machine that is new. }
procedure TUploadTest.TestNothingStaysForTheNextFile;
var
  I: Integer;
begin
  for I := 1 to 5 do
    FPool.Call('inspect', UploadRequest('a.txt', 'a'));
  CheckEquals(1, LoadModule('build/modules/Upload').Calls);
end;

procedure TUploadTest.TestLargeFile;
begin
  Check(Pos('"ok" : true', FPool.Call('inspect', UploadRequest('a.txt',
    StringOfChar('a', 60 * 1024 * 1024)))) > 0);
end;

{ It has more than the memory of the machine by far, and the module reads its two ends. }
procedure TUploadTest.TestFileOfAnySize;
var
  Film: TFilm;
begin
  Film := TFilm.Create;
  try
    Check(Pos('"ok" : true', FPool.Call('check', '{"allow": "mp4"}', 0, Said, Film.Part, Film.Size)) > 0);
    CheckEquals(100, FLast);
    Check(Pos('"not_allowed"', FPool.Call('check', '{}', 0, nil, Film.Part, Film.Size)) > 0);
  finally
    Film.Free;
  end;
end;

procedure TUploadTest.TestSourceThatEnds;
begin
  try
    FPool.Call('check', '{}', 0, nil, NoPart, 5000);
    Fail('It went on.');
  except
    on EReadError do ;
  end;
  try
    FPool.Call('check', '{}', 0, nil, ShortPart, 5000);
    Fail('It went on.');
  except
    on E: EModule do Check(Pos('has not given', E.Message) > 0, E.Message);
  end;
  { Without a source }
  try
    FPool.Call('check', '{}');
    Fail('It went on.');
  except
    on EModuleFailed do ;
  end;
end;

procedure TUploadTest.TestSourceThatNobodyReads;
var
  Machine: TMachine;
begin
  { A source that nobody reads }
  Machine := TMachine.Create('build/x86_64/Picture');
  try
    CheckEquals('hello', Machine.Call('echo', 'hello', 10000, nil, NoPart, 5000));
  finally
    Machine.Free;
  end;
end;

procedure TUploadTest.TestProgressFromAnotherComputer;
var
  Film: TFilm;
  Folder, Key: string;
  Modules: TDeployedModules;
  Server: TModuleServer;
  Remote: TRemoteModule;
  Settings: TRemoteSettings;
  Data: RawByteString;
  I: Integer;
begin
  Folder := GetTempDir(False) + Format('misihi-upload-%d/', [GetProcessID]);
  CreateDir(Folder);
  FpSymlink(PAnsiChar(ExpandFileName('build/modules/Upload')), PAnsiChar(Folder + 'upload'));
  SaveBytes(Folder + 'modules.json', '{"version": 1, "modules": {"upload": {}}}');
  Modules := nil;
  Server := nil;
  Remote := nil;
  Film := TFilm.Create;
  Key := NewKey;
  try
    Modules := TDeployedModules.Create(Folder);
    Server := TModuleServer.Create(Modules, Format('{"listen": "127.0.0.1", "port": 0, "clients": ' +
      '{"shop": {"key": "%s", "modules": ["upload"]}}}', [Key]));
    Settings.Address := '127.0.0.1:' + IntToStr(Server.Port);
    Settings.Client := 'shop';
    Settings.Key := KeyOf(Key);
    Settings.Module := 'upload';
    Settings.Timeout := 30000;
    Remote := TRemoteModule.Create(Settings);
    Data := UploadRequest('a.txt', StringOfChar('a', 8000000));
    { The connection is used again. }
    for I := 1 to 2 do
    begin
      FCount := 0;
      FLast := -1;
      Check(Pos('"ok" : true', Remote.Call('inspect', Data, Said)) > 0);
      CheckEquals('', FSaid);
      CheckEquals(100, FLast);
      Check(FCount > 50, IntToStr(FCount));
      Check(Pos('"ok" : true', Remote.Call('inspect', Data)) > 0);
    end;
    try
      Remote.Call('inspect', Data, Interrupted);
      Fail('It went on.');
    except
      on EAbort do ;
    end;
    Check(Pos('"ok" : true', Remote.Call('inspect', Data)) > 0);
    { The module reads through the network, with and without progress. }
    FLast := -1;
    Check(Pos('"ok" : true', Remote.Call('check', '{"allow": "mp4"}', Said, Film.Part, Film.Size)) > 0);
    CheckEquals(100, FLast);
    Check(Pos('"not_allowed"', Remote.Call('check', '{}', nil, Film.Part, Film.Size)) > 0);
    try
      Remote.Call('check', '{}', nil, NoPart, 5000);
      Fail('It went on.');
    except
      on EReadError do ;
    end;
    Check(Pos('"ok" : true', Remote.Call('inspect', Data)) > 0);
  finally
    Film.Free;
    Remote.Free;
    Server.Free;
    Modules.Free;
    DeleteFile(Folder + 'modules.json');
    FpUnlink(Folder + 'upload');
    RemoveDir(Folder);
  end;
end;

initialization
  RegisterTest(TUploadTest.Suite);
end.
