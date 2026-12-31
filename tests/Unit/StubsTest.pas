unit StubsTest;

interface

uses
  SysUtils, Classes, TestFramework, Misihi.Image, Misihi.Stubs;

type
  TStubsTest = class(TTestCase)
  private
    FFolder: string;
    function Declared(const Types: string): string;
    function IdentityOf(const Types: string): string;
    { Line and reason }
    procedure Refused(const Types, Reason: string; Line: Integer = 0);
    function Changed: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestReads;
    procedure TestIdentityStays;
    procedure TestIdentityChanges;
    procedure TestRefuses;
    procedure TestRefusesFiles;
    procedure TestFiles;
    procedure TestManifest;
    procedure TestManifestStaysWithoutNeed;
    procedure TestFilesOfOthersStay;
    procedure TestMark;
    procedure TestAnotherTarget;
    procedure TestCallbacks;
    procedure TestCallbacksNextToFunctions;
  end;

implementation

const
  Plain = 'IPicture = interface function Thumbnail(const Photo: TBytes; Size: Integer): TBytes; end;';
  Manifest = '{'#10'  "name": "small", "note": "functions [",'#10'  "functions": ["old", "IPicture.Gone"],'#10 +
    '  "memory":   64'#10'}'#10;

procedure TStubsTest.SetUp;
begin
  FFolder := GetTempDir(False) + Format('misihi-stubs-%d/', [GetProcessID]);
  ForceDirectories(FFolder);
end;

procedure TStubsTest.TearDown;
var
  Name: string;
begin
  for Name in ['PictureApi.pas', 'PictureStub.pas', 'PictureServe.pas', 'module.json', 'OtherApi.pas',
    'OrdersHostApi.pas', 'OrdersHostStub.pas', 'OrdersHostServe.pas', 'ItemsHostApi.pas'] do
    DeleteFile(FFolder + Name);
  RemoveDir(FFolder);
end;

function TStubsTest.Declared(const Types: string): string;
begin
  Result := 'unit PictureApi;'#10'interface'#10'uses SysUtils;'#10'type'#10 + Types + #10'implementation'#10'end.'#10;
end;

function TStubsTest.IdentityOf(const Types: string): string;
var
  Declaration: TDeclaration;
begin
  Declaration := TDeclaration.Create('PictureApi.pas', Declared(Types));
  try
    Result := Declaration[0].Identity;
  finally
    Declaration.Free;
  end;
end;

procedure TStubsTest.TestReads;
var
  Declaration: TDeclaration;
  Method: TStubMethod;
begin
  Declaration := TDeclaration.Create('/x/PictureApi.pas', '{ interface } unit PictureApi; {$mode delphi} interface'#10 +
    'const Best: array[0..1] of Integer = (1, 2); Name = ''type;'';'#10 +
    'type TKind = (kiOne, kiTwo); (* a comment } *) TIds = type TArray<Int64>; IPicture = interface;'#10 +
    'IPicture = interface(IInterface) [''{00000000-0000-0000-0000-000000000001}'']'#10 +
    'procedure Mix(A, B: Integer; var C: TKind; const D: TIds = nil; out &End: string); // procedure No;'#10 +
    'function Count: Integer; end; ISecond = interface function Count(): Integer; end;'#10 +
    'function Helper(const A: Integer): Integer;'#10'implementation type broken');
  try
    CheckEquals(2, Declaration.Count);
    CheckEquals('Picture', Declaration[0].ShortName);
    CheckEquals(2, Declaration[0].Methods.Count);
    Method := TStubMethod(Declaration[0].Methods[0]);
    CheckEquals('procedure Mix(A: Integer; B: Integer; var C: TKind; const D: TIds; out &End: string)', Method.Heading);
    CheckEquals('IPicture.Mix', Declaration[0].WireName(Method));
    CheckEquals('ISecond.Count', Declaration[1].WireName(TStubMethod(Declaration[1].Methods[0])));
  finally
    Declaration.Free;
  end;
end;

{ What does not change the bytes }
procedure TStubsTest.TestIdentityStays;
begin
  CheckEquals(IdentityOf(Plain), IdentityOf('{ More }'#10'TUnused = (a, b);'#10 +
    'IPicture = interface(IUnknown) function thumbnail(Photo: TBytes; SIZE: LongInt = 5): TBytes; end;'));
  CheckEquals(16, Length(IdentityOf(Plain)));
  CheckEquals(IdentityOf('TIds = array of Int64; IPicture = interface procedure A(B: TIds); end;'),
    IdentityOf('IPicture = interface procedure A(B: TArray<Int64>); end;'));
  { Programs that were built with an older version still have to fit. }
  CheckEquals('1aae5156e3cc1ea6', IdentityOf(Plain));
end;

procedure TStubsTest.TestIdentityChanges;
const
  Others: array[0..8] of string = (
    'IPicture = interface function Thumbnail(const Photo: TBytes; Size: Int64): TBytes; end;',
    'IPicture = interface function Thumbnail(const Size: TBytes; Photo: Integer): TBytes; end;',
    'IPicture = interface function Thumbnail(var Photo: TBytes; Size: Integer): TBytes; end;',
    'IPicture = interface procedure Thumbnail(const Photo: TBytes; Size: Integer); end;',
    'IPicture = interface function Thumb(const Photo: TBytes; Size: Integer): TBytes; end;',
    'IPicture = interface function Thumbnail(const Photo: TBytes; Size: Integer): TBytes; procedure B; end;',
    'IImage = interface function Thumbnail(const Photo: TBytes; Size: Integer): TBytes; end;',
    'TSize = record W, H: Integer; end; IPicture = interface function Thumbnail(P: TSize): TBytes; end;',
    { Two fields of the same type have changed places. }
    'TSize = record H, W: Integer; end; IPicture = interface function Thumbnail(P: TSize): TBytes; end;');
var
  Seen: TStringList;
  Text: string;
begin
  Seen := TStringList.Create;
  try
    Seen.Add(IdentityOf(Plain));
    for Text in Others do
    begin
      CheckEquals(-1, Seen.IndexOf(IdentityOf(Text)), Text);
      Seen.Add(IdentityOf(Text));
    end;
    CheckNotEquals(IdentityOf('TA = (a, b); IPicture = interface procedure C(D: TA); end;'),
      IdentityOf('TA = (b, a); IPicture = interface procedure C(D: TA); end;'));
  finally
    Seen.Free;
  end;
end;

procedure TStubsTest.Refused(const Types, Reason: string; Line: Integer);
begin
  try
    IdentityOf(Types);
  except
    on E: EStubError do
    begin
      Check(Pos(Reason, E.Message) > 0, E.Message);
      if Line > 0 then
        CheckEquals(Line, E.Line, E.Message);
      Exit;
    end;
  end;
  Fail('It was read: ' + Types);
end;

procedure TStubsTest.TestRefuses;
begin
  Refused('IPicture = interface'#10'procedure A(B: TStream);'#10'end;', 'TStream cannot be the type of B', 6);
  Refused('IPicture = interface procedure A(B: Pointer); end;', 'Pointer cannot be');
  Refused('IPicture = interface procedure A(B: NativeInt); end;', 'NativeInt cannot be');
  Refused('IPicture = interface procedure A(B: Extended); end;', 'Extended cannot be');
  Refused('IPicture = interface procedure A(B: array of Integer); end;', 'a type with a name');
  Refused('IPicture = interface procedure A(B); end;', 'B needs a type');
  Refused('IPicture = interface procedure A; procedure a(B: Integer); end;', 'declared twice');
  Refused('IPicture = interface procedure A(B: Byte; b: Byte); end;', 'declared twice');
  Refused('IPicture = interface procedure A(Result: Byte); end;', 'cannot be the name');
  Refused('IPicture = interface property A: Integer read GetA; end;', 'functions and procedures only');
  Refused('IPicture = interface procedure A; overload; end;', 'overload');
  Refused('IPicture = interface(IOther) procedure A; end;', 'another interface');
  Refused('IPicture = interface end;', 'has no functions');
  Refused('Picture = interface procedure A; end;', 'begin with I');
  Refused('TA = (a = 1, b); IPicture = interface procedure C(D: TA); end;', 'cannot have numbers');
  Refused('TA = set of Byte; IPicture = interface procedure C(D: TA); end;', 'enumerations, records');
  Refused('TA = class end; IPicture = interface procedure C; end;', 'enumerations, records');
  Refused('TA = array[0..3] of Integer; IPicture = interface procedure C(D: TA); end;', 'without bounds');
  Refused('TA = array of Byte; IPicture = interface procedure C(D: TA); end;', 'Use TBytes');
  Refused('TA = record case Integer of 0: (A: Integer); end; IPicture = interface procedure C; end;', 'fields only');
  Refused('TA = record B: TA; end; IPicture = interface procedure C; end;', 'TA cannot be');
  Refused('{$ifdef LINUX} IPicture = interface procedure C; end; {$endif}', 'the same everywhere', 5);
  Refused('TA = Integer;', 'no interface in it');
  Refused('IPicture = interface procedure A;', 'functions and procedures only');
  Refused('{ never', 'does not end');
end;

procedure TStubsTest.TestRefusesFiles;

  procedure Try_(const Name, Text, Reason: string);
  begin
    if Text <> '' then
      SaveBytes(FFolder + Name, Text);
    try
      UpdateStubs(FFolder + Name);
      Fail(Reason);
    except
      on E: EStubError do Check(Pos(Reason, E.Message) > 0, E.Message);
    end;
    Check(not FileExists(FFolder + 'PictureStub.pas'), 'nothing was written');
  end;

begin
  Try_('Picture.pas', '', 'ends with Api.pas');
  Try_('PictureApi.pas', '', 'does not exist');
  Try_('OtherApi.pas', Declared(Plain), 'not like its file');
  SaveBytes(FFolder + 'module.json', '{"name": "a", "functions": []');
  Try_('PictureApi.pas', Declared(Plain), 'cannot be read');
  SaveBytes(FFolder + 'module.json', '{"name": "a"}');
  Try_('PictureApi.pas', Declared(Plain), 'no list of functions');
  SaveBytes(FFolder + 'module.json', '{"name": "a", "functions": [], "check": "IPicture.Thumbnail"}');
  Try_('PictureApi.pas', Declared(Plain), 'without data');
end;

function TStubsTest.Changed: string;
var
  List: TStringList;
  I: Integer;
begin
  List := TStringList.Create;
  try
    UpdateStubs(FFolder + 'PictureApi.pas', List);
    for I := 0 to List.Count - 1 do
      List[I] := ExtractFileName(List[I]);
    Result := List.CommaText;
  finally
    List.Free;
  end;
end;

procedure TStubsTest.TestFiles;
var
  Text: string;
begin
  SaveBytes(FFolder + 'PictureApi.pas', Declared(Plain));
  CheckEquals('PictureStub.pas,PictureServe.pas', Changed);
  CheckEquals('', Changed, 'they are right');
  Text := LoadBytes(FFolder + 'PictureStub.pas');
  Check(Pos('function Picture(const Module_: string = ''picture''): IPicture;', Text) > 0, Text);
  SaveBytes(FFolder + 'PictureStub.pas', Text + '{ changed }');
  CheckEquals('PictureStub.pas', Changed);
  Check(LoadBytes(FFolder + 'PictureStub.pas') = Text, 'made again');
  CheckEquals(FFolder + 'PictureApi.pas', DeclarationOf(FFolder + 'PictureStub.pas'));
  CheckEquals(FFolder + 'PictureApi.pas', DeclarationOf(FFolder + 'PictureServe.pas'));
  CheckEquals('', DeclarationOf(FFolder + 'PictureApi.pas'));
  CheckEquals('', DeclarationOf(FFolder + 'OtherStub.pas'));
  CheckEquals('', DeclarationOf(FFolder + 'Stub.pas'));
end;

procedure TStubsTest.TestManifest;
begin
  SaveBytes(FFolder + 'PictureApi.pas', Declared(Plain));
  SaveBytes(FFolder + 'module.json', Manifest);
  CheckEquals('PictureStub.pas,PictureServe.pas,module.json', Changed);
  CheckEquals(StringReplace(Manifest, '["old", "IPicture.Gone"]', '["old", "IPicture.Thumbnail"]', []),
    LoadBytes(FFolder + 'module.json'), 'only the list');
  Check(Pos('= ''small''', LoadBytes(FFolder + 'PictureStub.pas')) > 0, 'the name of the module');
  CheckEquals('', Changed);
end;

procedure TStubsTest.TestManifestStaysWithoutNeed;
const
  Right = '{"name":"p","functions":[ "IPicture.Thumbnail" ]}';
begin
  SaveBytes(FFolder + 'PictureApi.pas', Declared(Plain));
  SaveBytes(FFolder + 'module.json', Right);
  Changed;
  CheckEquals(Right, LoadBytes(FFolder + 'module.json'));
end;

procedure TStubsTest.TestFilesOfOthersStay;
begin
  SaveBytes(FFolder + 'PictureApi.pas', Declared(Plain));
  SaveBytes(FFolder + 'PictureServe.pas', 'unit PictureServe;');
  try
    Changed;
    Fail('It was written over.');
  except
    on E: EStubError do Check(Pos('Somebody wrote this file', E.Message) > 0, E.Message);
  end;
  CheckEquals('unit PictureServe;', LoadBytes(FFolder + 'PictureServe.pas'));
  Check(not FileExists(FFolder + 'PictureStub.pas'), 'and nothing else');
  CheckEquals('', DeclarationOf(FFolder + 'PictureServe.pas'));
end;

procedure TStubsTest.TestMark;
var
  Declaration: TDeclaration;
begin
  Declaration := TDeclaration.Create('PictureApi.pas', Declared(Plain));
  try
    CheckEquals('IPicture:' + Declaration[0].Identity + ';', InterfacesOf('x'#0 + Declaration[0].Mark + #0'y'));
  finally
    Declaration.Free;
  end;
  CheckEquals('', InterfacesOf('misihi.interfaces misihi.interface= misihi.interface=IA:12; misihi.interface='));
  CheckEquals('IA:0123456789abcdef;IB:0123456789abcdef;', InterfacesOf('misihi.interface=IB:0123456789abcdef;' +
    'misihi.interface=IA:0123456789abcdef; misihi.interface=IB:0123456789abcdef;'), 'sorted, and once');
end;

{ A module that calls its host will need this. }
procedure TStubsTest.TestAnotherTarget;
var
  Declaration: TDeclaration;
  Target: TStubTarget;
  Text: string;
begin
  Declaration := TDeclaration.Create('PictureApi.pas', Declared(Plain));
  try
    Target.UnitName := 'My.Host';
    Target.CallName := 'CallHost';
    Text := WriteCaller(Declaration, 'PictureBack', Target);
    Check(Pos('My.Host.CallHost(FModule_, ''IPicture.Thumbnail''', Text) > 0, Text);
    Text := WriteProvider(Declaration, 'PictureHost', Target);
    Check(Pos('My.Host.Provide(''IPicture.Thumbnail''', Text) > 0, Text);
    CheckEquals(0, Pos('Misihi.Module', Text));
  finally
    Declaration.Free;
  end;
end;

{ The module calls, and the program answers. }
procedure TStubsTest.TestCallbacks;
var
  Text: string;
begin
  Check(IsHostDeclaration('modules/OrdersHostApi.pas'));
  Check(not IsHostDeclaration('modules/OrdersApi.pas'));
  Check(not IsHostDeclaration('modules/HostApi.pas'), 'a module called Host');
  SaveBytes(FFolder + 'OrdersHostApi.pas', 'unit OrdersHostApi;'#10'interface'#10'type'#10 +
    'IOrders = interface function Find(Id: Integer): string; end;'#10'implementation'#10'end.'#10);
  UpdateStubs(FFolder + 'OrdersHostApi.pas');
  Text := LoadBytes(FFolder + 'OrdersHostStub.pas');
  Check(Pos('function Orders: IOrders;', Text) > 0, Text);
  Check(Pos('Misihi.Module.HostCall(''IOrders.Find'', Out_.Take)', Text) > 0, Text);
  Check(Pos('Misihi.Module.NeedCallbacks(''misihi.callback=IOrders:', Text) > 0, Text);
  CheckEquals(0, Pos('FModule_', Text));
  Text := LoadBytes(FFolder + 'OrdersHostServe.pas');
  Check(Pos('Misihi.Callbacks.RegisterCallback(''IOrders.Find''', Text) > 0, Text);
  Check(Pos('Misihi.Callbacks.RegisterCallbackInterface(''misihi.interface=IOrders:', Text) > 0, Text);
  CheckEquals(0, Pos('Misihi.Module', Text));
end;

procedure TStubsTest.TestCallbacksNextToFunctions;
const
  Orders = 'unit OrdersHostApi;'#10'interface'#10'type'#10'IOrders = interface procedure Find; %send;'#10'implementation'#10'end.'#10;

  function Lists: string;
  begin
    Result := LoadBytes(FFolder + 'module.json');
  end;

begin
  SaveBytes(FFolder + 'module.json', '{"functions": ["a]", "IPicture.Gone"], "memory": 64}');
  SaveBytes(FFolder + 'PictureApi.pas', Declared(Plain));
  SaveBytes(FFolder + 'OrdersHostApi.pas', Format(Orders, ['']));
  UpdateStubs(FFolder + 'OrdersHostApi.pas');
  CheckEquals('{"functions": ["a]", "IPicture.Gone"],'#10'  "callbacks": ["IOrders.Find"], "memory": 64}', Lists, 'a new list');
  UpdateStubs(FFolder + 'PictureApi.pas');
  CheckEquals('{"functions": ["a]", "IPicture.Thumbnail"],'#10'  "callbacks": ["IOrders.Find"], "memory": 64}', Lists, 'the other one stays');
  SaveBytes(FFolder + 'module.json', '{"functions": ["a"], "callbacks": ["mail", "IOrders.Gone", "IItems.Get", "INone.Get"]}');
  SaveBytes(FFolder + 'ItemsHostApi.pas', 'unit ItemsHostApi;');
  SaveBytes(FFolder + 'OrdersHostApi.pas', Format(Orders, ['procedure Count; ']));
  UpdateStubs(FFolder + 'OrdersHostApi.pas');
  CheckEquals('{"functions": ["a"], "callbacks": ["mail", "IItems.Get", "IOrders.Find", "IOrders.Count"]}', Lists,
    'those of others stay');
end;

initialization
  RegisterTest(TStubsTest.Suite);
end.
