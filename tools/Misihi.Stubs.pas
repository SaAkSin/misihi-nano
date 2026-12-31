(* Makes the units that call the functions of a module, and those that answer, from interfaces
  in Pascal. The declaration is a unit of its own, which both sides use:

    unit PictureApi;
    interface
    uses SysUtils;
    type
      IPicture = interface
        function Thumbnail(const Photo: TBytes; Size: Integer): TBytes;
      end;
    implementation
    end.

  PictureStub.pas is for the application: Thumb := Picture.Thumbnail(Photo, 200);
  PictureServe.pas is for the module: ProvidePicture(TPicture.Create); Serve;

  Such a unit may have constants, enumerations, records, lists and interfaces. Both sides carry
  the identity of the declaration, a hash of all that decides how the bytes are read. The data
  itself is described in Misihi.Data.

  A module may also call functions of the program that runs it. A declaration for that has a name
  such as OrdersHostApi.pas, and the sides change: OrdersHostStub.pas is for the module, and
  OrdersHostServe.pas for the program (see Misihi.Callbacks). *)
unit Misihi.Stubs;

{$ifdef FPC}{$mode delphi}{$H+}{$endif}

interface

uses
  SysUtils, Classes, Contnrs;

type
  { Line is 0 when it is about the file as a whole. }
  EStubError = class(Exception)
  public
    FileName: string;
    Line: Integer;
    constructor Create(const AFileName: string; ALine: Integer; const Text: string);
  end;

  TValueKind = (vkInt8, vkUInt8, vkInt16, vkUInt16, vkInt32, vkUInt32, vkInt64, vkUInt64, vkBoolean,
    vkChar, vkSingle, vkDouble, vkCurrency, vkText, vkUtf8, vkBytes, vkEnum, vkRecord, vkList);

  TValueType = class
  public
    Kind: TValueKind;
    { As it is written in Pascal }
    Name: string;
    { vkEnum: the names of the values. vkRecord: the fields, with their TValueType }
    Items: TStringList;
    { vkList }
    Item: TValueType;
    constructor Create(AKind: TValueKind; const AName: string);
    destructor Destroy; override;
    { What it is made of, for the identity }
    function Shape: string;
  end;

  TParamMode = (pmValue, pmConst, pmVar, pmOut);

  TStubParam = class
  public
    Name: string;
    Mode: TParamMode;
    ValueType: TValueType;
  end;

  TStubMethod = class
  public
    Name: string;
    { TStubParam }
    Params: TObjectList;
    { nil for a procedure }
    Answer: TValueType;
    constructor Create;
    destructor Destroy; override;
    { Without the word function, the class and the last semicolon }
    function Heading(const ClassName: string = ''): string;
  end;

  TStubInterface = class
  public
    { IPicture }
    Name: string;
    { TStubMethod }
    Methods: TObjectList;
    constructor Create;
    destructor Destroy; override;
    { Picture }
    function ShortName: string;
    function Shape: string;
    { 16 hexadecimal digits, never all 0 }
    function Identity: string;
    { What the file of a module has in its data, for Misihi.Pool }
    function Mark: string;
    { The same in a module that calls them }
    function CallbackMark: string;
    { The name for calls: IPicture.Thumbnail }
    function WireName(Method: TStubMethod): string;
  end;

  { A unit with interfaces }
  TDeclaration = class
  private
    FFileName, FUnitName: string;
    FTypes: TStringList;
    FAll, FInterfaces: TObjectList;
    function GetCount: Integer;
    function GetInterface(Index: Integer): TStubInterface;
  public
    { Raises EStubError. FileName is for its messages and for the name of the unit. }
    constructor Create(const AFileName, Source: string);
    destructor Destroy; override;
    property FileName: string read FFileName;
    property UnitName: string read FUnitName;
    property Count: Integer read GetCount;
    property Interfaces[Index: Integer]: TStubInterface read GetInterface; default;
  end;

  { Where a unit gets the bytes from }
  TStubTarget = record
    { WriteCaller: the unit with a function(const Name, Func: string; const Data: RawByteString):
      RawByteString. WriteProvider: the unit with Provide and ProvideInterface }
    UnitName: string;
    { WriteCaller: that function }
    CallName: string;
    { WriteCaller: the procedure that takes the mark of the callbacks. '' for calls to modules, which
      also have the name of the module as the first parameter }
    NeedName: string;
    { WriteProvider: '' means Provide and ProvideInterface }
    ProvideName, InterfaceName: string;
  end;

const
  { An application calls a module }
  ModuleCaller: TStubTarget = (UnitName: 'Misihi.Modules'; CallName: 'CallModule';
    NeedName: ''; ProvideName: ''; InterfaceName: '');
  { A module answers }
  ModuleProvider: TStubTarget = (UnitName: 'Misihi.Module'; CallName: '';
    NeedName: ''; ProvideName: 'Provide'; InterfaceName: 'ProvideInterface');
  { A module calls the program that runs it }
  HostCaller: TStubTarget = (UnitName: 'Misihi.Module'; CallName: 'HostCall';
    NeedName: 'NeedCallbacks'; ProvideName: ''; InterfaceName: '');
  { That program answers }
  HostProvider: TStubTarget = (UnitName: 'Misihi.Callbacks'; CallName: '';
    NeedName: ''; ProvideName: 'RegisterCallback'; InterfaceName: 'RegisterCallbackInterface');
  { What the names of the three units end with }
  ApiSuffix = 'Api';
  StubSuffix = 'Stub';
  ServeSuffix = 'Serve';
  { What comes before them when the module calls the program }
  HostSuffix = 'Host';

{ The source of a unit. ModuleName is the name that calls go to when the application gives none.
  '' takes the name of the interface. }
function WriteCaller(Declaration: TDeclaration; const UnitName: string; const Target: TStubTarget;
  const ModuleName: string = ''): string;
function WriteProvider(Declaration: TDeclaration; const UnitName: string; const Target: TStubTarget): string;

{ Makes both units next to a declaration such as PictureApi.pas, and brings the functions in
  module.json up to date when there is one, or the callbacks for a name such as OrdersHostApi.pas. Files that are right already stay as they are.
  Changed gets the names of the others. Nothing is written after an error. }
procedure UpdateStubs(const DeclarationFile: string; Changed: TStrings = nil);
{ The declaration that a unit such as PictureStub.pas or PictureServe.pas is made from. '' if
  there is none next to it, or if somebody else wrote the unit }
function DeclarationOf(const UnitFile: string): string;
{ Whether the module calls, and the program answers: OrdersHostApi.pas }
function IsHostDeclaration(const DeclarationFile: string): Boolean;
{ The declarations in the folder of a module }
procedure FindDeclarations(const Folder: string; List: TStrings);

implementation

uses
  md5, fpjson, jsonparser;

const
  { Changes with how Misihi.Data packs the values }
  Format_ = '1';
  Header = '{ Made by Arti Studio from ';

constructor EStubError.Create(const AFileName: string; ALine: Integer; const Text: string);
begin
  FileName := AFileName;
  Line := ALine;
  if ALine > 0 then
    inherited Create(Format('%s(%d): %s', [ExtractFileName(AFileName), ALine, Text]))
  else
    inherited Create(Format('%s: %s', [ExtractFileName(AFileName), Text]));
end;

function ReadFile(const FileName: string): RawByteString;
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, Stream.Size);
    if Result <> '' then
      Stream.ReadBuffer(Result[1], Length(Result));
  finally
    Stream.Free;
  end;
end;

procedure WriteFile(const FileName: string; const Text: RawByteString);
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    Stream.WriteBuffer(Text[1], Length(Text));
  finally
    Stream.Free;
  end;
end;

{ Names that are reserved words may be written with an & }
function Plain(const Name: string): string;
begin
  Result := LowerCase(StringReplace(Name, '&', '', []));
end;

{ TValueType }

constructor TValueType.Create(AKind: TValueKind; const AName: string);
begin
  Kind := AKind;
  Name := AName;
  Items := TStringList.Create;
end;

destructor TValueType.Destroy;
begin
  Items.Free;
  inherited Destroy;
end;

function TValueType.Shape: string;
const
  Names: array[TValueKind] of string = ('int8', 'uint8', 'int16', 'uint16', 'int32', 'uint32', 'int64',
    'uint64', 'boolean', 'char', 'single', 'double', 'currency', 'text', 'text', 'bytes', 'enum',
    'record', 'list');
var
  I: Integer;
begin
  Result := Names[Kind];
  if Kind = vkList then
    Exit(Result + '<' + Item.Shape + '>');
  if not (Kind in [vkEnum, vkRecord]) then Exit;
  Result := Result + '(';
  for I := 0 to Items.Count - 1 do
  begin
    Result := Result + Plain(Items[I]);
    if Kind = vkRecord then
      Result := Result + ':' + TValueType(Items.Objects[I]).Shape;
    Result := Result + ';';
  end;
  Result := Result + ')';
end;

{ TStubMethod }

constructor TStubMethod.Create;
begin
  Params := TObjectList.Create(True);
end;

destructor TStubMethod.Destroy;
begin
  Params.Free;
  inherited Destroy;
end;

function TStubMethod.Heading(const ClassName: string): string;
const
  Words: array[TParamMode] of string = ('', 'const ', 'var ', 'out ');
var
  I: Integer;
begin
  Result := 'procedure ';
  if Answer <> nil then
    Result := 'function ';
  Result := Result + ClassName + Name;
  for I := 0 to Params.Count - 1 do
    with TStubParam(Params[I]) do
    begin
      if I = 0 then
        Result := Result + '('
      else
        Result := Result + '; ';
      Result := Result + Words[Mode] + Name + ': ' + ValueType.Name;
    end;
  if Params.Count > 0 then
    Result := Result + ')';
  if Answer <> nil then
    Result := Result + ': ' + Answer.Name;
end;

{ TStubInterface }

constructor TStubInterface.Create;
begin
  Methods := TObjectList.Create(True);
end;

destructor TStubInterface.Destroy;
begin
  Methods.Free;
  inherited Destroy;
end;

function TStubInterface.ShortName: string;
begin
  Result := Copy(Name, 2, MaxInt);
end;

{ With the names of the parameters: two numbers that change places look the same otherwise. }
function TStubInterface.Shape: string;
var
  I, J: Integer;
begin
  Result := Format_ + ' ' + Plain(Name);
  for I := 0 to Methods.Count - 1 do
    with TStubMethod(Methods[I]) do
    begin
      Result := Result + #10 + Plain(Name);
      for J := 0 to Params.Count - 1 do
        with TStubParam(Params[J]) do
        begin
          Result := Result + ' ';
          if Mode = pmVar then
            Result := Result + 'var '
          else if Mode = pmOut then
            Result := Result + 'out ';
          Result := Result + Plain(Name) + ':' + ValueType.Shape;
        end;
      if Answer <> nil then
        Result := Result + ' = ' + Answer.Shape;
    end;
end;

function TStubInterface.Identity: string;
begin
  Result := Copy(LowerCase(MD5Print(MD5String(Shape))), 1, 16);
  if Result = '0000000000000000' then
    Result := '0000000000000001';
end;

function TStubInterface.Mark: string;
begin
  Result := 'misihi.interface=' + Name + ':' + Identity + ';';
end;

function TStubInterface.CallbackMark: string;
begin
  Result := 'misihi.callback=' + Name + ':' + Identity + ';';
end;

function TStubInterface.WireName(Method: TStubMethod): string;
begin
  Result := Name + '.' + StringReplace(Method.Name, '&', '', []);
end;

{ The reader of declarations }

type
  TToken = record
    { '' at the end }
    Text: string;
    Line: Integer;
  end;

  TParser = class
  private
    FOwner: TDeclaration;
    FSource: string;
    FTokens: array of TToken;
    FCount, FAt: Integer;
    procedure Fail(const Text: string);
    procedure FailAt(Line: Integer; const Text: string);
    procedure Split;
    function Text: string;
    function IsWord(const Word: string): Boolean;
    function Peek(const Word: string): Boolean;
    procedure Expect(const Word: string);
    function Identifier(const What: string): string;
    procedure SkipTo(const Ends: array of string);
    procedure AddType(const Name: string; ValueType: TValueType);
    function New(Kind: TValueKind; const Name: string): TValueType;
    function ReadType(const Where: string): TValueType;
    procedure ReadEnum(const Name: string);
    procedure ReadRecord(const Name: string);
    procedure ReadInterface(const Name: string);
    procedure ReadMethod(Owner: TStubInterface);
    procedure ReadTypes;
  public
    procedure Run;
  end;

procedure TParser.FailAt(Line: Integer; const Text: string);
begin
  raise EStubError.Create(FOwner.FileName, Line, Text);
end;

procedure TParser.Fail(const Text: string);
begin
  FailAt(FTokens[FAt].Line, Text);
end;

procedure TParser.Split;
var
  I, From, Line, Start: Integer;

  procedure Add(const Text: string);
  begin
    if FCount = Length(FTokens) then
      SetLength(FTokens, FCount * 2 + 64);
    FTokens[FCount].Text := Text;
    FTokens[FCount].Line := Start;
    Inc(FCount);
  end;

  procedure SkipComment(const Close: string);
  var
    Directive: string;
  begin
    From := I;
    while (I <= Length(FSource)) and (Copy(FSource, I, Length(Close)) <> Close) do
    begin
      if FSource[I] = #10 then
        Inc(Line);
      Inc(I);
    end;
    if I > Length(FSource) then
      FailAt(Start, 'The comment does not end.');
    if FSource[From] = '$' then
    begin
      Directive := LowerCase(Copy(FSource, From + 1, I - From - 1));
      { Both sides would not see the same. }
      if (Copy(Directive, 1, 2) = 'if') or (Copy(Directive, 1, 2) = 'i ') or
        (Copy(Directive, 1, 8) = 'include ') then
        FailAt(Start, 'A declaration cannot have {$' + Directive + '}. It has to be the same everywhere.');
    end;
    Inc(I, Length(Close));
  end;

begin
  Line := 1;
  I := 1;
  if Copy(FSource, 1, 3) = #$EF#$BB#$BF then
    I := 4;
  while I <= Length(FSource) do
  begin
    Start := Line;
    From := I;
    case FSource[I] of
      #10:
        begin
          Inc(Line);
          Inc(I);
        end;
      #0..#9, #11..' ': Inc(I);
      '{':
        begin
          Inc(I);
          SkipComment('}');
        end;
      'A'..'Z', 'a'..'z', '_', '&':
        begin
          Inc(I);
          while (I <= Length(FSource)) and (FSource[I] in ['A'..'Z', 'a'..'z', '_', '0'..'9']) do Inc(I);
          Add(Copy(FSource, From, I - From));
        end;
      '''':
        begin
          repeat Inc(I) until (I > Length(FSource)) or (FSource[I] in ['''', #10]);
          if (I > Length(FSource)) or (FSource[I] = #10) then
            FailAt(Start, 'The text does not end.');
          Inc(I);
          Add(Copy(FSource, From, I - From));
        end;
    else
      if Copy(FSource, I, 2) = '(*' then
      begin
        Inc(I, 2);
        SkipComment('*)');
      end
      else if Copy(FSource, I, 2) = '//' then
        while (I <= Length(FSource)) and (FSource[I] <> #10) do Inc(I)
      else
      begin
        Inc(I);
        Add(FSource[From]);
      end;
    end;
  end;
  Start := Line;
  Add('');
end;

function TParser.Text: string;
begin
  Result := FTokens[FAt].Text;
end;

function TParser.IsWord(const Word: string): Boolean;
begin
  Result := SameText(Text, Word);
end;

{ Takes the word if it is there }
function TParser.Peek(const Word: string): Boolean;
begin
  Result := IsWord(Word);
  if Result then
    Inc(FAt);
end;

procedure TParser.Expect(const Word: string);
begin
  if Peek(Word) then Exit;
  if Text = '' then
    Fail(Format('"%s" is missing at the end.', [Word]));
  Fail(Format('"%s" is expected, and not "%s".', [Word, Text]));
end;

function TParser.Identifier(const What: string): string;
begin
  Result := Text;
  if (Result = '') or not (Result[1] in ['A'..'Z', 'a'..'z', '_', '&']) then
    Fail(Format('The name of %s is expected.', [What]));
  Inc(FAt);
end;

procedure TParser.SkipTo(const Ends: array of string);
var
  Word: string;
begin
  while Text <> '' do
  begin
    for Word in Ends do
      if IsWord(Word) then Exit;
    Inc(FAt);
  end;
end;

procedure TParser.AddType(const Name: string; ValueType: TValueType);
begin
  if FOwner.FTypes.IndexOf(Plain(Name)) >= 0 then
    Fail(Name + ' is declared twice.');
  FOwner.FTypes.AddObject(Plain(Name), ValueType);
end;

function TParser.New(Kind: TValueKind; const Name: string): TValueType;
begin
  Result := TValueType.Create(Kind, Name);
  FOwner.FAll.Add(Result);
end;

function BaseKind(const Name: string; out Kind: TValueKind): Boolean;
const
  Known: array[0..27] of record Name: string; Kind: TValueKind; end = (
    (Name: 'integer'; Kind: vkInt32), (Name: 'longint'; Kind: vkInt32), (Name: 'int32'; Kind: vkInt32),
    (Name: 'cardinal'; Kind: vkUInt32), (Name: 'longword'; Kind: vkUInt32), (Name: 'uint32'; Kind: vkUInt32),
    (Name: 'dword'; Kind: vkUInt32), (Name: 'shortint'; Kind: vkInt8), (Name: 'int8'; Kind: vkInt8),
    (Name: 'byte'; Kind: vkUInt8), (Name: 'uint8'; Kind: vkUInt8), (Name: 'smallint'; Kind: vkInt16),
    (Name: 'int16'; Kind: vkInt16), (Name: 'word'; Kind: vkUInt16), (Name: 'uint16'; Kind: vkUInt16),
    (Name: 'int64'; Kind: vkInt64), (Name: 'uint64'; Kind: vkUInt64), (Name: 'qword'; Kind: vkUInt64),
    (Name: 'boolean'; Kind: vkBoolean), (Name: 'ansichar'; Kind: vkChar), (Name: 'single'; Kind: vkSingle),
    (Name: 'double'; Kind: vkDouble), (Name: 'tdatetime'; Kind: vkDouble), (Name: 'currency'; Kind: vkCurrency),
    (Name: 'string'; Kind: vkText), (Name: 'rawbytestring'; Kind: vkText), (Name: 'utf8string'; Kind: vkUtf8),
    (Name: 'tbytes'; Kind: vkBytes));
var
  I: Integer;
begin
  for I := 0 to High(Known) do
    if Known[I].Name = Name then
    begin
      Kind := Known[I].Kind;
      Exit(True);
    end;
  Result := False;
end;

{ A name, or TArray<...>. The types have to be there before they are used, as in Pascal. }
function TParser.ReadType(const Where: string): TValueType;
var
  Name: string;
  Kind: TValueKind;
  Item: TValueType;
  I: Integer;
begin
  if IsWord('array') then
    Fail(Format('Give the list of %s a type with a name, such as TItems = array of TItem.', [Where]));
  if IsWord('set') or (Text = '^') or (Text = '(') or IsWord('record') then
    Fail(Format('The type of %s has to be a name.', [Where]));
  Name := Identifier('the type of ' + Where);
  if SameText(Name, 'TArray') and Peek('<') then
  begin
    Item := ReadType(Where);
    Expect('>');
    Result := New(vkList, 'TArray<' + Item.Name + '>');
    Result.Item := Item;
    Exit;
  end;
  { A type of the declaration hides one of the compiler. }
  I := FOwner.FTypes.IndexOf(Plain(Name));
  if I >= 0 then
    Exit(TValueType(FOwner.FTypes.Objects[I]));
  if BaseKind(LowerCase(Name), Kind) then
    Exit(New(Kind, Name));
  Dec(FAt);
  Fail(Format('%s cannot be the type of %s. A call takes numbers, Boolean, string, TBytes, TDateTime, and the ' +
    'enumerations, records and lists that are declared above it in this file.', [Name, Where]));
  Result := nil;
end;

procedure TParser.ReadEnum(const Name: string);
var
  Enum: TValueType;
begin
  Enum := New(vkEnum, Name);
  repeat
    Enum.Items.Add(Identifier('a value'));
    if IsWord('=') or (Text = ':') then
      Fail('The values of ' + Name + ' cannot have numbers.');
  until not Peek(',');
  Expect(')');
  AddType(Name, Enum);
end;

procedure TParser.ReadRecord(const Name: string);
var
  Item: TValueType;
  FieldType: TValueType;
  First, I: Integer;
  Field: string;
begin
  Item := New(vkRecord, Name);
  while not Peek('end') do
  begin
    if IsWord('case') or IsWord('function') or IsWord('procedure') or IsWord('class') or IsWord('property') or
      IsWord('constructor') or IsWord('const') or IsWord('type') or IsWord('private') or IsWord('strict') then
      Fail('A record in a declaration has fields only.');
    if Peek('public') then Continue;
    First := Item.Items.Count;
    repeat
      Field := Identifier('a field');
      for I := 0 to Item.Items.Count - 1 do
        if Plain(Item.Items[I]) = Plain(Field) then
          Fail(Field + ' is declared twice.');
      Item.Items.Add(Field);
    until not Peek(',');
    Expect(':');
    FieldType := ReadType(Item.Items[First]);
    for I := First to Item.Items.Count - 1 do
      Item.Items.Objects[I] := FieldType;
    if not IsWord('end') then
      Expect(';');
  end;
  if Item.Items.Count = 0 then
    Fail(Name + ' has no fields.');
  AddType(Name, Item);
end;

procedure TParser.ReadMethod(Owner: TStubInterface);
var
  Method: TStubMethod;
  Param: TStubParam;
  Mode: TParamMode;
  ParamType: TValueType;
  IsFunction: Boolean;
  First, I, Depth: Integer;
begin
  IsFunction := IsWord('function');
  if not IsFunction and not IsWord('procedure') then
    Fail(Format('%s has functions and procedures only.', [Owner.Name]));
  Inc(FAt);
  Method := TStubMethod.Create;
  Owner.Methods.Add(Method);
  Method.Name := Identifier('a function');
  if Length(Owner.WireName(Method)) > 255 then
    Fail('The name is too long.');
  for I := 0 to Owner.Methods.Count - 2 do
    if Plain(TStubMethod(Owner.Methods[I]).Name) = Plain(Method.Name) then
      Fail(Method.Name + ' is declared twice. Functions for calls need names of their own.');
  if Peek('(') and not Peek(')') then
  begin
    repeat
      Mode := pmValue;
      if Peek('const') then Mode := pmConst
      else if Peek('var') then Mode := pmVar
      else if Peek('out') then Mode := pmOut;
      First := Method.Params.Count;
      repeat
        Param := TStubParam.Create;
        Method.Params.Add(Param);
        Param.Name := Identifier('a parameter');
        Param.Mode := Mode;
        { Names that the units have for themselves }
        if (Param.Name[Length(Param.Name)] = '_') or SameText(Param.Name, 'Result') or SameText(Param.Name, 'Self') then
          Fail(Param.Name + ' cannot be the name of a parameter here.');
        for I := 0 to Method.Params.Count - 2 do
          if Plain(TStubParam(Method.Params[I]).Name) = Plain(Param.Name) then
            Fail(Param.Name + ' is declared twice.');
      until not Peek(',');
      if Text <> ':' then
        Fail(Param.Name + ' needs a type.');
      Inc(FAt);
      ParamType := ReadType(Param.Name);
      for I := First to Method.Params.Count - 1 do
        TStubParam(Method.Params[I]).ValueType := ParamType;
      if Peek('=') then
      begin
        { The compiler takes it from the interface. }
        Depth := 0;
        while (Text <> '') and ((Depth > 0) or (Text <> ';') and (Text <> ')')) do
        begin
          if Text = '(' then Inc(Depth)
          else if Text = ')' then Dec(Depth);
          Inc(FAt);
        end;
      end;
    until not Peek(';');
    Expect(')');
  end;
  if IsFunction then
  begin
    Expect(':');
    Method.Answer := ReadType('the result');
  end;
  Expect(';');
  if IsWord('overload') or IsWord('stdcall') or IsWord('cdecl') or IsWord('safecall') or IsWord('register') or
    IsWord('deprecated') then
    Fail(Format('"%s" is not possible in a declaration.', [Text]));
end;

procedure TParser.ReadInterface(const Name: string);
var
  Item: TStubInterface;
begin
  { It is declared later. }
  if Peek(';') then Exit;
  if Peek('(') then
  begin
    if not Peek('IInterface') and not Peek('IUnknown') then
      Fail(Name + ' cannot come from another interface.');
    Expect(')');
  end;
  if (Length(Name) < 2) or not (Name[1] in ['I', 'i']) or not (Name[2] in ['A'..'Z', 'a'..'z', '_']) then
    Fail(Name + ' has to begin with I, as in IPicture.');
  Item := TStubInterface.Create;
  FOwner.FInterfaces.Add(Item);
  Item.Name := Name;
  { The identifier for COM is not needed. }
  if Peek('[') then
  begin
    SkipTo([']']);
    Expect(']');
  end;
  while not Peek('end') do
    ReadMethod(Item);
  if Item.Methods.Count = 0 then
    Fail(Name + ' has no functions.');
  Expect(';');
end;

procedure TParser.ReadTypes;
var
  Name: string;
  Item, Alias: TValueType;
begin
  while (Text <> '') and not IsWord('const') and not IsWord('type') and not IsWord('var') and
    not IsWord('function') and not IsWord('procedure') and not IsWord('implementation') do
  begin
    Name := Identifier('a type');
    Expect('=');
    if Peek('interface') then
    begin
      ReadInterface(Name);
      Continue;
    end;
    if Peek('packed') and not IsWord('record') then
      Fail('Only a record can be packed here.');
    if Peek('(') then
      ReadEnum(Name)
    else if Peek('record') then
      ReadRecord(Name)
    else if Peek('array') then
    begin
      if Text = '[' then
        Fail(Name + ' has to be a list without bounds: array of.');
      Expect('of');
      Item := New(vkList, Name);
      Item.Item := ReadType('the items');
      { The same as TBytes, and much faster than one by one }
      if Item.Item.Kind = vkUInt8 then
        Fail('Use TBytes for a list of bytes.');
      AddType(Name, Item);
    end
    else
    begin
      Peek('type');
      if IsWord('class') or IsWord('object') or IsWord('set') or IsWord('reference') or IsWord('procedure') or
        IsWord('function') or IsWord('dispinterface') or (Text = '^') then
        Fail('A declaration has enumerations, records, lists and interfaces only.');
      Item := ReadType(Name);
      { The same thing under another name }
      Alias := New(Item.Kind, Name);
      Alias.Items.Assign(Item.Items);
      Alias.Item := Item.Item;
      AddType(Name, Alias);
    end;
    Expect(';');
  end;
end;

procedure TParser.Run;
var
  I, J: Integer;
begin
  Split;
  Expect('unit');
  FOwner.FUnitName := Identifier('the unit');
  while Peek('.') do
    FOwner.FUnitName := FOwner.FUnitName + '.' + Identifier('the unit');
  if not SameText(FOwner.FUnitName, ChangeFileExt(ExtractFileName(FOwner.FileName), '')) then
    Fail(Format('The unit is called %s, and not like its file.', [FOwner.FUnitName]));
  SkipTo(['interface']);
  Expect('interface');
  repeat
    SkipTo(['type', 'implementation']);
    if not Peek('type') then Break;
    ReadTypes;
  until False;
  Expect('implementation');
  if FOwner.Count = 0 then
    FailAt(0, 'There is no interface in it, such as IPicture = interface.');
  for I := 0 to FOwner.Count - 1 do
    for J := 0 to I - 1 do
      if SameText(FOwner[I].Name, FOwner[J].Name) then
        FailAt(0, FOwner[I].Name + ' is declared twice.');
end;

{ TDeclaration }

constructor TDeclaration.Create(const AFileName, Source: string);
var
  Parser: TParser;
begin
  FFileName := AFileName;
  FTypes := TStringList.Create;
  FAll := TObjectList.Create(True);
  FInterfaces := TObjectList.Create(True);
  Parser := TParser.Create;
  try
    Parser.FOwner := Self;
    Parser.FSource := Source;
    Parser.Run;
  finally
    Parser.Free;
  end;
end;

destructor TDeclaration.Destroy;
begin
  FInterfaces.Free;
  FAll.Free;
  FTypes.Free;
  inherited Destroy;
end;

function TDeclaration.GetCount: Integer;
begin
  Result := FInterfaces.Count;
end;

function TDeclaration.GetInterface(Index: Integer): TStubInterface;
begin
  Result := TStubInterface(FInterfaces[Index]);
end;

{ The writer }

type
  TWriter = class
  private
    FLines: TStringList;
    { The types that have a procedure to write them and a function to read them, in their order }
    FPuts, FGets: TStringList;
    procedure Line(const Text: string = '');
    procedure Need(List: TStringList; ValueType: TValueType);
    function Helper(ValueType: TValueType): string;
    function PutText(ValueType: TValueType; const Value: string): string;
    function GetText(ValueType: TValueType): string;
    procedure WriteHelpers;
    procedure Start(Declaration: TDeclaration; const UnitName, OtherUnit: string);
    procedure Identities(Declaration: TDeclaration);
  public
    constructor Create;
    destructor Destroy; override;
  end;

constructor TWriter.Create;
begin
  FLines := TStringList.Create;
  FLines.LineBreak := #10;
  FPuts := TStringList.Create;
  FGets := TStringList.Create;
end;

destructor TWriter.Destroy;
begin
  FGets.Free;
  FPuts.Free;
  FLines.Free;
  inherited Destroy;
end;

procedure TWriter.Line(const Text: string);
begin
  FLines.Add(Text);
end;

{ TArray<TArray<TSize>> has the name TArrayOfTArrayOfTSize. }
function TWriter.Helper(ValueType: TValueType): string;
begin
  Result := StringReplace(ValueType.Name, '<', 'Of', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '', [rfReplaceAll]);
  Result := StringReplace(Result, '&', '', [rfReplaceAll]) + '_';
end;

{ What a type is made of comes first. }
procedure TWriter.Need(List: TStringList; ValueType: TValueType);
var
  I: Integer;
begin
  if (ValueType = nil) or not (ValueType.Kind in [vkRecord, vkList]) or
    (List.IndexOf(Helper(ValueType)) >= 0) then Exit;
  if ValueType.Kind = vkList then
    Need(List, ValueType.Item)
  else
    for I := 0 to ValueType.Items.Count - 1 do
      Need(List, TValueType(ValueType.Items.Objects[I]));
  List.AddObject(Helper(ValueType), ValueType);
end;

function TWriter.PutText(ValueType: TValueType; const Value: string): string;
begin
  case ValueType.Kind of
    vkInt8: Result := 'Out_.PutByte(Byte(%s));';
    vkUInt8: Result := 'Out_.PutByte(%s);';
    vkInt16: Result := 'Out_.PutWord(Word(%s));';
    vkUInt16: Result := 'Out_.PutWord(%s);';
    vkInt32: Result := 'Out_.PutLong(LongWord(%s));';
    vkUInt32: Result := 'Out_.PutLong(%s);';
    vkInt64: Result := 'Out_.PutInt64(%s);';
    vkUInt64: Result := 'Out_.PutUInt64(%s);';
    vkBoolean: Result := 'Out_.PutBoolean(%s);';
    vkChar: Result := 'Out_.PutByte(Ord(%s));';
    vkSingle: Result := 'Out_.PutSingle(%s);';
    vkDouble: Result := 'Out_.PutDouble(%s);';
    vkCurrency: Result := 'Out_.PutCurrency(%s);';
    vkText, vkUtf8: Result := 'Out_.PutText(%s);';
    vkBytes: Result := 'Out_.PutBytes(%s);';
    vkEnum:
      if ValueType.Items.Count <= 256 then
        Result := 'Out_.PutByte(Ord(%s));'
      else
        Result := 'Out_.PutLong(Ord(%s));';
  else
    Result := 'Put' + Helper(ValueType) + '(Out_, %s);';
  end;
  Result := Format(Result, [Value]);
end;

function TWriter.GetText(ValueType: TValueType): string;
begin
  case ValueType.Kind of
    vkInt8: Result := 'ShortInt(In_.GetByte)';
    vkUInt8: Result := 'In_.GetByte';
    vkInt16: Result := 'SmallInt(In_.GetWord)';
    vkUInt16: Result := 'In_.GetWord';
    vkInt32: Result := 'LongInt(In_.GetLong)';
    vkUInt32: Result := 'In_.GetLong';
    vkInt64: Result := 'In_.GetInt64';
    vkUInt64: Result := 'In_.GetUInt64';
    vkBoolean: Result := 'In_.GetBoolean';
    vkChar: Result := 'AnsiChar(In_.GetByte)';
    vkSingle: Result := 'In_.GetSingle';
    vkDouble: Result := 'In_.GetDouble';
    vkCurrency: Result := 'In_.GetCurrency';
    vkText: Result := 'In_.GetText';
    vkUtf8: Result := 'In_.GetUtf8';
    vkBytes: Result := 'In_.GetBytes';
    vkEnum: Result := Format('%s(In_.GetIndex(%d))', [ValueType.Name, ValueType.Items.Count]);
  else
    Result := 'Get' + Helper(ValueType) + '(In_)';
  end;
end;

procedure TWriter.WriteHelpers;
var
  I, J: Integer;
  Item: TValueType;
begin
  for I := 0 to FPuts.Count - 1 do
  begin
    Item := TValueType(FPuts.Objects[I]);
    Line(Format('procedure Put%s(var Out_: TDataWriter; const Value_: %s);', [FPuts[I], Item.Name]));
    if Item.Kind = vkList then
    begin
      Line('var');
      Line('  I_: Integer;');
      Line('begin');
      Line('  Out_.PutCount(Length(Value_));');
      Line('  for I_ := 0 to High(Value_) do');
      Line('    ' + PutText(Item.Item, 'Value_[I_]'));
    end
    else
    begin
      Line('begin');
      for J := 0 to Item.Items.Count - 1 do
        Line('  ' + PutText(TValueType(Item.Items.Objects[J]), 'Value_.' + Item.Items[J]));
    end;
    Line('end;');
    Line;
  end;
  for I := 0 to FGets.Count - 1 do
  begin
    Item := TValueType(FGets.Objects[I]);
    Line(Format('function Get%s(var In_: TDataReader): %s;', [FGets[I], Item.Name]));
    if Item.Kind = vkList then
    begin
      Line('var');
      Line('  I_: Integer;');
      Line('begin');
      Line('  Result := nil;');
      Line('  SetLength(Result, In_.GetCount);');
      Line('  for I_ := 0 to High(Result) do');
      Line('    Result[I_] := ' + GetText(Item.Item) + ';');
    end
    else
    begin
      Line('begin');
      for J := 0 to Item.Items.Count - 1 do
        Line('  Result.' + Item.Items[J] + ' := ' + GetText(TValueType(Item.Items.Objects[J])) + ';');
    end;
    Line('end;');
    Line;
  end;
end;

{ The declaration comes last, so that its names count. }
procedure TWriter.Start(Declaration: TDeclaration; const UnitName, OtherUnit: string);
begin
  Line(Header + ExtractFileName(Declaration.FileName) + '. Do not change it: every build of the module and');
  Line('  "arti stub" make it again. }');
  Line('unit ' + UnitName + ';');
  Line;
  Line('{$mode delphi}{$H+}{$hints off}');
  Line;
  Line('interface');
  Line;
  Line('uses');
  Line('  SysUtils, Misihi.Data, ' + OtherUnit + ', ' + Declaration.UnitName + ';');
  Line;
end;

procedure TWriter.Identities(Declaration: TDeclaration);
var
  I: Integer;
begin
  Line('const');
  for I := 0 to Declaration.Count - 1 do
    Line(Format('  %sIdentity_ = QWord($%s);', [Declaration[I].ShortName, Declaration[I].Identity]));
end;

function WriteCaller(Declaration: TDeclaration; const UnitName: string; const Target: TStubTarget;
  const ModuleName: string): string;
var
  W: TWriter;
  Item: TStubInterface;
  Method: TStubMethod;
  Param: TStubParam;
  Default_, ClassName, Call: string;
  I, J, K: Integer;
  HasAnswer: Boolean;
begin
  W := TWriter.Create;
  try
    W.Start(Declaration, UnitName, Target.UnitName);
    for I := 0 to Declaration.Count - 1 do
    begin
      Item := Declaration[I];
      Default_ := ModuleName;
      if Default_ = '' then
        Default_ := LowerCase(Item.ShortName);
      if Target.NeedName <> '' then
      begin
        W.Line('{ Each function is a call to the program that runs the module. It raises EHostCall. }');
        W.Line(Format('function %s: %s;', [Item.ShortName, Item.Name]));
      end
      else
      begin
        W.Line('{ Each function is a call. Any number of threads may call. }');
        W.Line(Format('function %s(const Module_: string = %s): %s;', [Item.ShortName, QuotedStr(Default_), Item.Name]));
      end;
      for J := 0 to Item.Methods.Count - 1 do
      begin
        Method := TStubMethod(Item.Methods[J]);
        W.Need(W.FGets, Method.Answer);
        for K := 0 to Method.Params.Count - 1 do
        begin
          Param := TStubParam(Method.Params[K]);
          if Param.Mode <> pmOut then
            W.Need(W.FPuts, Param.ValueType);
          if Param.Mode in [pmVar, pmOut] then
            W.Need(W.FGets, Param.ValueType);
        end;
      end;
    end;
    W.Line;
    W.Line('implementation');
    W.Line;
    W.Identities(Declaration);
    W.Line;
    W.Line('type');
    for I := 0 to Declaration.Count - 1 do
    begin
      Item := Declaration[I];
      W.Line(Format('  T%sStub_ = class(TInterfacedObject, %s)', [Item.ShortName, Item.Name]));
      if Target.NeedName = '' then
      begin
        W.Line('  private');
        W.Line('    FModule_: string;');
      end;
      W.Line('  public');
      for J := 0 to Item.Methods.Count - 1 do
        W.Line('    ' + TStubMethod(Item.Methods[J]).Heading + ';');
      W.Line('  end;');
      W.Line;
    end;
    W.WriteHelpers;
    for I := 0 to Declaration.Count - 1 do
    begin
      Item := Declaration[I];
      ClassName := Format('T%sStub_', [Item.ShortName]);
      for J := 0 to Item.Methods.Count - 1 do
      begin
        Method := TStubMethod(Item.Methods[J]);
        HasAnswer := Method.Answer <> nil;
        for K := 0 to Method.Params.Count - 1 do
          HasAnswer := HasAnswer or (TStubParam(Method.Params[K]).Mode in [pmVar, pmOut]);
        W.Line(Method.Heading(ClassName + '.') + ';');
        W.Line('var');
        W.Line('  Out_: TDataWriter;');
        W.Line('  In_: TDataReader;');
        W.Line('begin');
        W.Line(Format('  Out_.Start(%sIdentity_);', [Item.ShortName]));
        for K := 0 to Method.Params.Count - 1 do
        begin
          Param := TStubParam(Method.Params[K]);
          if Param.Mode <> pmOut then
            W.Line('  ' + W.PutText(Param.ValueType, Param.Name));
        end;
        Call := 'FModule_, ';
        if Target.NeedName <> '' then
          Call := '';
        Call := Format('%s.%s(%s%s, Out_.Take)', [Target.UnitName, Target.CallName, Call,
          QuotedStr(Item.WireName(Method))]);
        W.Line('  In_.Start(' + Call + ');');
        if Method.Answer <> nil then
          W.Line('  Result := ' + W.GetText(Method.Answer) + ';');
        if HasAnswer then
          for K := 0 to Method.Params.Count - 1 do
          begin
            Param := TStubParam(Method.Params[K]);
            if Param.Mode in [pmVar, pmOut] then
              W.Line('  ' + Param.Name + ' := ' + W.GetText(Param.ValueType) + ';');
          end;
        W.Line('  In_.Done;');
        W.Line('end;');
        W.Line;
      end;
      if Target.NeedName <> '' then
      begin
        W.Line(Format('function %s: %s;', [Item.ShortName, Item.Name]));
        W.Line('begin');
        W.Line('  { The program that runs the module looks for this text in its file. }');
        W.Line(Format('  %s.%s(%s);', [Target.UnitName, Target.NeedName, QuotedStr(Item.CallbackMark)]));
        W.Line('  Result := ' + ClassName + '.Create;');
        W.Line('end;');
        W.Line;
        Continue;
      end;
      W.Line(Format('function %s(const Module_: string): %s;', [Item.ShortName, Item.Name]));
      W.Line('var');
      W.Line('  Stub_: ' + ClassName + ';');
      W.Line('begin');
      W.Line('  Stub_ := ' + ClassName + '.Create;');
      W.Line('  Stub_.FModule_ := Module_;');
      W.Line('  Result := Stub_;');
      W.Line('end;');
      W.Line;
    end;
    W.Line('end.');
    Result := W.FLines.Text;
  finally
    W.Free;
  end;
end;

function WriteProvider(Declaration: TDeclaration; const UnitName: string; const Target: TStubTarget): string;
var
  W: TWriter;
  Item: TStubInterface;
  Method: TStubMethod;
  Param: TStubParam;
  Call, ProvideName, InterfaceName: string;
  I, J, K: Integer;

  { A function of the unit, for a method }
  function FunctionName: string;
  begin
    Result := Item.ShortName + '_' + StringReplace(Method.Name, '&', '', []) + '_';
  end;

begin
  ProvideName := Target.ProvideName;
  if ProvideName = '' then
    ProvideName := 'Provide';
  InterfaceName := Target.InterfaceName;
  if InterfaceName = '' then
    InterfaceName := 'ProvideInterface';
  W := TWriter.Create;
  try
    W.Start(Declaration, UnitName, Target.UnitName);
    for I := 0 to Declaration.Count - 1 do
    begin
      Item := Declaration[I];
      W.Line('{ Calls go to Target_. Its class has all functions of the declaration, or does not compile. }');
      W.Line(Format('procedure Provide%s(Target_: %s);', [Item.ShortName, Item.Name]));
      for J := 0 to Item.Methods.Count - 1 do
      begin
        Method := TStubMethod(Item.Methods[J]);
        W.Need(W.FPuts, Method.Answer);
        for K := 0 to Method.Params.Count - 1 do
        begin
          Param := TStubParam(Method.Params[K]);
          if Param.Mode <> pmOut then
            W.Need(W.FGets, Param.ValueType);
          if Param.Mode in [pmVar, pmOut] then
            W.Need(W.FPuts, Param.ValueType);
        end;
      end;
    end;
    W.Line;
    W.Line('implementation');
    W.Line;
    W.Identities(Declaration);
    W.Line;
    W.Line('var');
    for I := 0 to Declaration.Count - 1 do
      W.Line(Format('  %sTarget_: %s;', [Declaration[I].ShortName, Declaration[I].Name]));
    W.Line;
    W.WriteHelpers;
    for I := 0 to Declaration.Count - 1 do
    begin
      Item := Declaration[I];
      for J := 0 to Item.Methods.Count - 1 do
      begin
        Method := TStubMethod(Item.Methods[J]);
        W.Line(Format('function %s(const Data_: RawByteString): RawByteString;', [FunctionName]));
        W.Line('var');
        W.Line('  In_: TDataReader;');
        W.Line('  Out_: TDataWriter;');
        for K := 0 to Method.Params.Count - 1 do
        begin
          Param := TStubParam(Method.Params[K]);
          W.Line('  ' + Param.Name + ': ' + Param.ValueType.Name + ';');
        end;
        if Method.Answer <> nil then
          W.Line('  Answer_: ' + Method.Answer.Name + ';');
        W.Line('begin');
        W.Line(Format('  In_.Start(Data_, %sIdentity_);', [Item.ShortName]));
        Call := '';
        for K := 0 to Method.Params.Count - 1 do
        begin
          Param := TStubParam(Method.Params[K]);
          if Param.Mode <> pmOut then
            W.Line('  ' + Param.Name + ' := ' + W.GetText(Param.ValueType) + ';');
          if K > 0 then
            Call := Call + ', ';
          Call := Call + Param.Name;
        end;
        W.Line('  In_.Done;');
        if Call <> '' then
          Call := '(' + Call + ')';
        Call := Item.ShortName + 'Target_.' + Method.Name + Call + ';';
        if Method.Answer <> nil then
          Call := 'Answer_ := ' + Call;
        W.Line('  ' + Call);
        W.Line('  Out_.Start;');
        if Method.Answer <> nil then
          W.Line('  ' + W.PutText(Method.Answer, 'Answer_'));
        for K := 0 to Method.Params.Count - 1 do
        begin
          Param := TStubParam(Method.Params[K]);
          if Param.Mode in [pmVar, pmOut] then
            W.Line('  ' + W.PutText(Param.ValueType, Param.Name));
        end;
        W.Line('  Result := Out_.Take;');
        W.Line('end;');
        W.Line;
      end;
      W.Line(Format('procedure Provide%s(Target_: %s);', [Item.ShortName, Item.Name]));
      W.Line('begin');
      W.Line(Format('  %sTarget_ := Target_;', [Item.ShortName]));
      if Target.UnitName = ModuleProvider.UnitName then
        W.Line('  { A hot swap looks for this text in the file of the module. }');
      W.Line(Format('  %s.%s(%s);', [Target.UnitName, InterfaceName, QuotedStr(Item.Mark)]));
      for J := 0 to Item.Methods.Count - 1 do
      begin
        Method := TStubMethod(Item.Methods[J]);
        W.Line(Format('  %s.%s(%s, %s);', [Target.UnitName, ProvideName, QuotedStr(Item.WireName(Method)), FunctionName]));
      end;
      W.Line('end;');
      W.Line;
    end;
    W.Line('end.');
    Result := W.FLines.Text;
  finally
    W.Free;
  end;
end;

{ Files }

{ PictureApi.pas becomes Picture }
function BaseOf(const FileName, Suffix: string): string;
begin
  Result := ChangeFileExt(FileName, '');
  if (Length(ExtractFileName(Result)) <= Length(Suffix)) or
    not SameText(Copy(Result, Length(Result) - Length(Suffix) + 1, MaxInt), Suffix) or
    not SameText(ExtractFileExt(FileName), '.pas') then Exit('');
  SetLength(Result, Length(Result) - Length(Suffix));
end;

function IsMade(const FileName: string): Boolean;
begin
  Result := Copy(ReadFile(FileName), 1, Length(Header)) = Header;
end;

function IsHostDeclaration(const DeclarationFile: string): Boolean;
begin
  Result := BaseOf(DeclarationFile, HostSuffix + ApiSuffix) <> '';
end;

function DeclarationOf(const UnitFile: string): string;
var
  Base: string;
begin
  Result := '';
  Base := BaseOf(UnitFile, StubSuffix);
  if Base = '' then
    Base := BaseOf(UnitFile, ServeSuffix);
  if (Base <> '') and FileExists(Base + ApiSuffix + '.pas') and (not FileExists(UnitFile) or IsMade(UnitFile)) then
    Result := Base + ApiSuffix + '.pas';
end;

procedure FindDeclarations(const Folder: string; List: TStrings);
var
  Search: TSearchRec;
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(Folder);
  if FindFirst(Dir + '*' + ApiSuffix + '.pas', 0, Search) = 0 then
    repeat
      if BaseOf(Search.Name, ApiSuffix) <> '' then
        List.Add(Dir + Search.Name);
    until FindNext(Search) <> 0;
  FindClose(Search);
end;

{ IPicture.Thumbnail, which only this unit gives to functions }
function IsWireName(const Name: string): Boolean;
begin
  Result := (Length(Name) > 3) and (Name[1] = 'I') and (Name[2] in ['A'..'Z']) and (Pos('.', Name) > 0);
end;

{ The text of module.json with the functions of the declaration instead of those of the last
  one, or with the callbacks if the program answers them. Everything else stays as somebody wrote it. ModuleName is what the file says. }
function UpdateManifest(Declaration: TDeclaration; const FileName: string; const Text: RawByteString;
  out ModuleName: string): RawByteString;
var
  Data, List: TJSONData;
  Names, Old: TStringList;
  I, J, From: Integer;
  New, Check, Key, Suffix: string;
  Kept: Boolean;

  { The place behind the text in quotes that begins at Place }
  function AfterText(Place: Integer): Integer;
  begin
    Result := Place + 1;
    while (Result <= Length(Text)) and (Text[Result] <> '"') do
    begin
      if Text[Result] = '\' then
        Inc(Result);
      Inc(Result);
    end;
    Inc(Result);
  end;

  { The place behind the ] of the list that begins at Place }
  function AfterList(Place: Integer): Integer;
  begin
    Result := Place;
    while (Result <= Length(Text)) and (Text[Result] <> ']') do
      if Text[Result] = '"' then
        Result := AfterText(Result)
      else
        Inc(Result);
    Inc(Result);
  end;

  { The place of the [ after the key of the outer object. The text is JSON, which was read before. }
  function FindList(const ListKey: string): Integer;
  var
    Depth, After: Integer;
  begin
    Depth := 0;
    Result := 1;
    while Result <= Length(Text) do
    begin
      case Text[Result] of
        '{', '[': Inc(Depth);
        '}', ']': Dec(Depth);
        '"':
          begin
            After := AfterText(Result);
            if (Depth = 1) and (Copy(Text, Result, After - Result) = '"' + ListKey + '"') then
            begin
              Result := After;
              while (Result <= Length(Text)) and (Text[Result] in [#1..' ', ':']) do Inc(Result);
              if Copy(Text, Result, 1) = '[' then Exit;
            end;
            Result := After;
            Continue;
          end;
      end;
      Inc(Result);
    end;
    Result := 0;
  end;

begin
  Key := 'functions';
  Suffix := ApiSuffix;
  if IsHostDeclaration(Declaration.FileName) then
  begin
    Key := 'callbacks';
    Suffix := HostSuffix + ApiSuffix;
  end;
  Result := Text;
  Data := nil;
  Names := TStringList.Create;
  Old := TStringList.Create;
  try
    Names.CaseSensitive := True;
    try
      Data := GetJSON(Text);
    except
      on E: Exception do
        raise EStubError.Create(FileName, 0, 'It cannot be read. ' + E.Message);
    end;
    if not (Data is TJSONObject) then
      raise EStubError.Create(FileName, 0, 'It has to be an object.');
    ModuleName := TJSONObject(Data).Get('name', '');
    if TJSONObject(Data).Find('functions', jtArray) = nil then
      raise EStubError.Create(FileName, 0, 'It has no list of functions.');
    List := TJSONObject(Data).Find(Key);
    if (List <> nil) and (List.JSONType <> jtArray) then
      raise EStubError.Create(FileName, 0, Key + ' has to be a list of names.');
    if List <> nil then
      for I := 0 to List.Count - 1 do
      begin
        if List.Items[I].JSONType <> jtString then
          raise EStubError.Create(FileName, 0, Key + ' has to be a list of names.');
        Old.Add(List.Items[I].AsString);
        if not IsWireName(Old[I]) then
          Names.Add(Old[I]);
      end;
    { The functions of other declarations in the folder stay. }
    for I := 0 to Old.Count - 1 do
    begin
      if not IsWireName(Old[I]) then Continue;
      Kept := False;
      if FileExists(ExtractFilePath(FileName) + Copy(Old[I], 2, Pos('.', Old[I]) - 2) + Suffix + '.pas') and
        not SameText(Copy(Old[I], 2, Pos('.', Old[I]) - 2) + Suffix + '.pas', ExtractFileName(Declaration.FileName)) then
        Kept := True;
      for J := 0 to Declaration.Count - 1 do
        if SameText(Copy(Old[I], 1, Pos('.', Old[I]) - 1), Declaration[J].Name) then
          Kept := False;
      if Kept then
        Names.Add(Old[I]);
    end;
    for I := 0 to Declaration.Count - 1 do
      for J := 0 to Declaration[I].Methods.Count - 1 do
        Names.Add(Declaration[I].WireName(TStubMethod(Declaration[I].Methods[J])));
    Check := TJSONObject(Data).Get('check', '');
    if IsWireName(Check) then
      raise EStubError.Create(FileName, 0, Format('check calls a function without data, so it cannot be %s. ' +
        'Take it out, or name a function of Provide.', [Check]));
    if Names.Text = Old.Text then Exit;
    New := '';
    for I := 0 to Names.Count - 1 do
      New := New + ', "' + StringToJSONString(Names[I]) + '"';
    New := '[' + Copy(New, 3, MaxInt) + ']';
    if List = nil then
    begin
      { The first callbacks come behind the functions. }
      From := AfterList(FindList('functions'));
      I := From;
      New := ','#10'  "' + Key + '": ' + New;
    end
    else
    begin
      From := FindList(Key);
      I := AfterList(From);
    end;
    Result := Copy(Text, 1, From - 1) + New + Copy(Text, I, MaxInt);
  finally
    Old.Free;
    Names.Free;
    Data.Free;
  end;
end;

procedure UpdateStubs(const DeclarationFile: string; Changed: TStrings);
var
  Declaration: TDeclaration;
  Files: array[0..2] of record Name: string; Text: RawByteString; Needed: Boolean; end;
  Base, Manifest, ModuleName: string;
  Caller, Provider: TStubTarget;
  I: Integer;
begin
  Base := BaseOf(DeclarationFile, ApiSuffix);
  if Base = '' then
    raise EStubError.Create(DeclarationFile, 0, 'The name of a declaration ends with Api.pas, as in PictureApi.pas.');
  if not FileExists(DeclarationFile) then
    raise EStubError.Create(DeclarationFile, 0, 'The file does not exist.');
  Declaration := TDeclaration.Create(DeclarationFile, ReadFile(DeclarationFile));
  try
    ModuleName := '';
    Manifest := ExtractFilePath(DeclarationFile) + 'module.json';
    Files[2].Name := '';
    if FileExists(Manifest) then
    begin
      Files[2].Name := Manifest;
      Files[2].Text := UpdateManifest(Declaration, Manifest, ReadFile(Manifest), ModuleName);
    end;
    Files[0].Name := Base + StubSuffix + '.pas';
    Caller := ModuleCaller;
    Provider := ModuleProvider;
    if IsHostDeclaration(DeclarationFile) then
    begin
      Caller := HostCaller;
      Provider := HostProvider;
    end;
    Files[0].Text := WriteCaller(Declaration, ExtractFileName(Base) + StubSuffix, Caller, ModuleName);
    Files[1].Name := Base + ServeSuffix + '.pas';
    Files[1].Text := WriteProvider(Declaration, ExtractFileName(Base) + ServeSuffix, Provider);
  finally
    Declaration.Free;
  end;
  for I := 0 to High(Files) do
  begin
    Files[I].Needed := (Files[I].Name <> '') and
      (not FileExists(Files[I].Name) or (ReadFile(Files[I].Name) <> Files[I].Text));
    if Files[I].Needed and (I < 2) and FileExists(Files[I].Name) and not IsMade(Files[I].Name) then
      raise EStubError.Create(Files[I].Name, 0, 'Somebody wrote this file, so it is not made again. ' +
        'Give it another name.');
  end;
  for I := 0 to High(Files) do
    if Files[I].Needed then
    begin
      WriteFile(Files[I].Name, Files[I].Text);
      if Changed <> nil then
        Changed.Add(Files[I].Name);
    end;
end;

end.
