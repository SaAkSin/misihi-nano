{ Calls the module Album through the units that Misihi.Stubs makes. scripts/build.sh has to make
  it first. }
unit StubTest;

interface

uses
  BaseUnix, SysUtils, Classes, TestFramework, Misihi.Image, Misihi.Machine, Misihi.Pool, Misihi.Modules,
  Misihi.Server, AlbumApi, AlbumStub;

type
  TStubTest = class(TTestCase)
  private
    FFolder: string;
    { The module in Folder. Other gives it another declaration. }
    procedure Deploy(const Folder, Version: string; Other: Boolean = False);
    procedure Remove(const Folder: string);
    procedure CallAll(const Album: IAlbum);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestCalls;
    procedure TestLargeData;
    procedure TestErrors;
    procedure TestOtherDeclaration;
    procedure TestSwapOfAPool;
    procedure TestSwap;
    procedure TestSwapBeforeTheFirstCall;
    procedure TestOnAnotherComputer;
  end;

implementation

const
  Files: array[0..2] of string = ('module.json', 'Album', 'Album.img');
  Key = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';

var
  FarPort: Integer;

procedure TStubTest.SetUp;
begin
  FFolder := GetTempDir(False) + Format('misihi-stub-%d/', [GetProcessID]);
  ForceDirectories(FFolder);
end;

procedure TStubTest.TearDown;
var
  Name: string;
begin
  FpUnlink(FFolder + 'misihi');
  for Name in ['a', 'b', 'c'] do
    Remove(Name);
  RemoveDir(FFolder);
end;

procedure TStubTest.Remove(const Folder: string);
var
  Name, Module: string;
begin
  Module := FFolder + Folder + '/album/';
  for Name in Files do
    DeleteFile(Module + Name);
  RemoveDir(Module);
  DeleteFile(FFolder + Folder + '/modules.json');
  RemoveDir(FFolder + Folder);
end;

procedure TStubTest.Deploy(const Folder, Version: string; Other: Boolean);
var
  Name, Module: string;
  Data: RawByteString;
  I: Integer;
begin
  Module := FFolder + Folder + '/album/';
  ForceDirectories(Module);
  SaveBytes(FFolder + Folder + '/modules.json', '{"version": 1, "modules": {"album": {}}}');
  for Name in Files do
  begin
    if not FileExists('build/modules/Album/' + Name) then Continue;
    Data := LoadBytes('build/modules/Album/' + Name);
    if Name = 'module.json' then
      Data := StringReplace(Data, '0.1.0', Version, [])
    else if Other then
    begin
      I := Pos(RawByteString('misihi.interface=IAlbum:'), Data);
      Check(I > 0, 'the file says its declaration');
      Inc(I, Length('misihi.interface=IAlbum:'));
      if Data[I] = '0' then
        Data[I] := '1'
      else
        Data[I] := '0';
    end;
    SaveBytes(Module + Name, Data);
  end;
end;

procedure TStubTest.CallAll(const Album: IAlbum);
var
  Photos: TPhotos;
  Numbers: TNumbers;
  Size: TSize;
  Text: string;
  Names: TNames;
begin
  Check(TEncoding.ANSI.GetString(Album.Thumbnail(TEncoding.ANSI.GetBytes('abcdef'), 2)) = 'ab'#6, 'bytes');
  CheckEquals(1, Length(Album.Thumbnail(nil)), 'no bytes');

  CheckEquals(0, Length(Album.Same(nil)), 'an empty list');
  Photos := nil;
  SetLength(Photos, 2);
  Photos[1].Title := '사진 하나';
  Photos[1].Size.Width := -1;
  Photos[1].Size.Height := MaxInt;
  Photos[1].Taken := EncodeDate(2026, 12, 31) + 0.25;
  Photos[1].Color := coBlue;
  SetLength(Photos[1].Tags, 2);
  Photos[1].Tags[1] := 'x'#0'y';
  SetLength(Photos[1].Sizes, 3);
  Photos[1].Sizes[2].Height := 7;
  SetLength(Photos[1].Data, 1);
  Photos[1].Data[0] := 200;
  Photos := Album.Same(Photos);
  CheckEquals(2, Length(Photos));
  CheckEquals('', Photos[0].Title);
  Check(Photos[0].Color = coRed);
  CheckEquals('사진 하나', Photos[1].Title);
  CheckEquals(-1, Photos[1].Size.Width);
  CheckEquals(MaxInt, Photos[1].Size.Height);
  Check(Photos[1].Taken = EncodeDate(2026, 12, 31) + 0.25, 'a date');
  Check(Photos[1].Color = coBlue, 'an enumeration');
  CheckEquals(2, Length(Photos[1].Tags));
  Check(Photos[1].Tags[1] = 'x'#0'y', 'a text with a zero');
  CheckEquals(3, Length(Photos[1].Sizes));
  CheckEquals(7, Photos[1].Sizes[2].Height);
  CheckEquals(200, Photos[1].Data[0]);

  Numbers.A := -128 + 1; Numbers.B := 255; Numbers.C := -32767; Numbers.D := 65535;
  Numbers.E := -MaxInt; Numbers.F := $FFFFFFFF; Numbers.G := Low(Int64) + 1; Numbers.H := High(UInt64);
  Numbers.I := True; Numbers.J := #200; Numbers.K := 1.5; Numbers.L := -1e300; Numbers.M := 12.3456;
  Numbers := Album.Negate(Numbers);
  CheckEquals(127, Numbers.A);
  CheckEquals(255, Numbers.B);
  CheckEquals(32767, Numbers.C);
  CheckEquals(65535, Numbers.D);
  CheckEquals(MaxInt, Numbers.E);
  Check(Numbers.F = $FFFFFFFF, 'Cardinal');
  Check(Numbers.G = High(Int64), 'Int64');
  Check(Numbers.H = High(UInt64), 'UInt64');
  Check(not Numbers.I, 'Boolean');
  Check(Numbers.J = #200, 'AnsiChar');
  Check(Numbers.K = -1.5, 'Single');
  Check(Numbers.L = Double(1e300), 'Double');
  Check(Numbers.M = -12.3456, 'Currency');

  Size.Width := 3;
  Size.Height := 4;
  Album.Turn(Size, 1, Text);
  CheckEquals(4, Size.Width);
  CheckEquals(3, Size.Height);
  CheckEquals('4×3', Text);
  Names := nil;
  SetLength(Names, 2);
  Names[0] := '가';
  Names[1] := '나';
  CheckEquals('가→나', Album.Join(Names, '→'));
  Album.Nothing;
end;

procedure TStubTest.TestCalls;
begin
  CallAll(Album);
end;

procedure TStubTest.TestLargeData;
var
  Data: TBytes;
begin
  SetLength(Data, 10000000);
  CheckEquals(Length(Data) + 1, Length(Album.Thumbnail(Data, MaxInt)));
end;

procedure TStubTest.TestErrors;
begin
  try
    Album.Fail('안 됩니다.');
    Fail('It has to fail.');
  except
    on E: EModuleFailed do CheckEquals('EConvertError: 안 됩니다.', E.Message);
  end;
  try
    Album('nobody').Nothing;
    Fail('There is none.');
  except
    on E: EModule do Check(Pos('no module nobody', E.Message) > 0, E.Message);
  end;
end;

{ A caller that was built for another declaration. The function does not run. }
procedure TStubTest.TestOtherDeclaration;
var
  Data: RawByteString;
begin
  for Data in ['', '12345678', '1234567890123456'] do
    try
      CallModule('album', 'IAlbum.Nothing', Data);
      Fail('It has to be refused.');
    except
      on E: EModuleFailed do Check(Pos('EModuleInterface: ', E.Message) = 1, E.Message);
    end;
end;

procedure TStubTest.TestSwapOfAPool;
var
  Pool: TModulePool;
begin
  Deploy('a', '1');
  Deploy('b', '2');
  Deploy('c', '3', True);
  Pool := TModulePool.Create(FFolder + 'a/album');
  try
    Pool.HotSwap(FFolder + 'b/album');
    CheckEquals('2', Pool.Status.Version);
    try
      Pool.HotSwap(FFolder + 'c/album');
      Fail('It has to be refused.');
    except
      on E: EModuleOther do Check(Pos('another declaration (IAlbum)', E.Message) > 0, E.Message);
    end;
    { And one without any }
    try
      Pool.HotSwap('build/modules/Picture');
      Fail('It has to be refused.');
    except
      on E: EModuleOther do Check(Pos('(no declaration)', E.Message) > 0, E.Message);
    end;
    CheckEquals('2', Pool.Status.Version);
    CheckEquals('hello', Pool.Call('echo', 'hello'), 'the old one goes on');
  finally
    Pool.Free;
  end;
end;

procedure TStubTest.TestSwap;
var
  Modules: TDeployedModules;

  procedure Lead(const Folder: string);
  begin
    FpUnlink(FFolder + 'misihi');
    fpSymlink(PAnsiChar(Folder), PAnsiChar(FFolder + 'misihi'));
  end;

begin
  Deploy('a', '1');
  Deploy('b', '2', True);
  Deploy('c', '3');
  Lead('a');
  Modules := TDeployedModules.Create(FFolder + 'misihi');
  try
    CheckEquals('1', Modules.Pool('album').Status.Version);
    Lead('b');
    try
      Modules.Refresh;
    except
      { Or the thread of the modules was faster. }
      on E: EModuleOther do Check(Pos('another declaration', E.Message) > 0, E.Message);
    end;
    CheckEquals('1', Modules.Pool('album').Status.Version, 'refused');
    CheckEquals('hello', Modules.Call('album', 'echo', 'hello'));
    Lead('c');
    Modules.Refresh;
    CheckEquals('3', Modules.Pool('album').Status.Version, 'the same declaration');
  finally
    Modules.Free;
  end;
end;

{ No machine runs yet, but the program was built for the old one. }
procedure TStubTest.TestSwapBeforeTheFirstCall;
var
  Modules: TDeployedModules;
begin
  Deploy('a', '1');
  Deploy('b', '2', True);
  fpSymlink('a', PAnsiChar(FFolder + 'misihi'));
  Modules := TDeployedModules.Create(FFolder + 'misihi');
  try
    FpUnlink(FFolder + 'misihi');
    fpSymlink('b', PAnsiChar(FFolder + 'misihi'));
    try
      Modules.Refresh;
    except
      on E: EModuleOther do Check(Pos('another declaration', E.Message) > 0, E.Message);
    end;
    CheckEquals(FFolder + 'a/', Modules.Folder);
    CheckEquals('1', Modules.Pool('album').Status.Version);
  finally
    Modules.Free;
  end;
end;

{ The same stub. far is what modules.json calls the module of this server. }
procedure TStubTest.TestOnAnotherComputer;
var
  Modules: TDeployedModules;
  Server: TModuleServer;
begin
  Deploy('a', '1');
  Server := nil;
  Modules := TDeployedModules.Create(FFolder + 'a');
  try
    Server := TModuleServer.Create(Modules, Format('{"listen": "127.0.0.1", "port": %d, "clients": {"shop": ' +
      '{"key": "%s", "modules": ["album"]}}}', [FarPort, Key]));
    CallAll(Album('far'));
    try
      Album('far').Fail('No.');
      Fail('It has to fail.');
    except
      on E: EModuleFailed do CheckEquals('EConvertError: No.', E.Message);
    end;
  finally
    Server.Free;
    Modules.Free;
  end;
end;

{ What the stub finds with DeployedModules. tests/run.sh sets MISIHI_MODULES. }
procedure Prepare;
var
  Folder, Name: string;
begin
  Folder := GetEnvironmentVariable('MISIHI_MODULES') + '/';
  FarPort := 43000 + GetProcessID mod 2000;
  ForceDirectories(Folder + 'album');
  for Name in Files do
    if FileExists('build/modules/Album/' + Name) then
      SaveBytes(Folder + 'album/' + Name, LoadBytes('build/modules/Album/' + Name));
  SaveBytes(Folder + 'modules.json', Format('{"version": 1, "modules": {"album": {}, "far": {"server": ' +
    '"127.0.0.1:%d", "module": "album", "timeout": 20000}}}', [FarPort]));
  SaveBytes(Folder + 'keys.json', Format('{"127.0.0.1:%d": {"client": "shop", "key": "%s"}}', [FarPort, Key]));
end;

initialization
  Prepare;
  RegisterTest(TStubTest.Suite);
end.
