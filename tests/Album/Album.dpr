{ A module whose calls go through the units that Misihi.Stubs makes }
program Album;

uses
  SysUtils, Misihi.Module, AlbumApi, AlbumServe;

type
  TAlbum = class(TInterfacedObject, IAlbum)
  public
    function Thumbnail(const Photo: TBytes; Size: Integer): TBytes;
    function Same(const Photos: TPhotos): TPhotos;
    function Negate(const Numbers: TNumbers): TNumbers;
    procedure Turn(var Size: TSize; Times: Integer; out Text: string);
    function Join(const Names: TNames; const Between: UTF8String): UTF8String;
    procedure Nothing;
    procedure Fail(const Reason: string);
  end;

{ The first bytes, and how many there were }
function TAlbum.Thumbnail(const Photo: TBytes; Size: Integer): TBytes;
begin
  Result := Copy(Photo, 0, Size);
  SetLength(Result, Length(Result) + 1);
  Result[High(Result)] := Length(Photo) mod 251;
end;

function TAlbum.Same(const Photos: TPhotos): TPhotos;
begin
  Result := Photos;
end;

function TAlbum.Negate(const Numbers: TNumbers): TNumbers;
begin
  Result := Numbers;
  Result.A := -Numbers.A;
  Result.C := -Numbers.C;
  Result.E := -Numbers.E;
  Result.G := -Numbers.G;
  Result.I := not Numbers.I;
  Result.K := -Numbers.K;
  Result.L := -Numbers.L;
  Result.M := -Numbers.M;
end;

procedure TAlbum.Turn(var Size: TSize; Times: Integer; out Text: string);
var
  Before: TSize;
begin
  Before := Size;
  if Odd(Times) then
  begin
    Size.Width := Before.Height;
    Size.Height := Before.Width;
  end;
  Text := Format('%d×%d', [Size.Width, Size.Height]);
end;

function TAlbum.Join(const Names: TNames; const Between: UTF8String): UTF8String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Names) do
  begin
    if I > 0 then
      Result := Result + Between;
    Result := Result + Names[I];
  end;
end;

procedure TAlbum.Nothing;
begin
end;

procedure TAlbum.Fail(const Reason: string);
begin
  raise EConvertError.Create(Reason);
end;

function Echo(const Data: RawByteString): RawByteString;
begin
  Result := Data;
end;

{ Calls callbacks: a name and data in each line, with a tab between. Answers with what comes back }
function Ask(const Data: RawByteString): RawByteString;
var
  Lines: TStringArray;
  Line: string;
  Tab: Integer;
begin
  Result := '';
  Lines := string(Data).Split([#10]);
  for Line in Lines do
  begin
    Tab := Pos(#9, Line);
    if Result <> '' then
      Result := Result + #10;
    try
      Result := Result + HostCall(Copy(Line, 1, Tab - 1), Copy(Line, Tab + 1, MaxInt));
    except
      on E: EHostCall do Result := Result + 'EHostCall: ' + E.Message;
    end;
  end;
end;

{ Sends so many bytes, or asks for so many }
function AskMuch(const Data: RawByteString): RawByteString;
begin
  Result := IntToStr(Length(HostCall('test.much', StringOfChar('x', StrToInt(Data)))));
end;

{ A GUID, numbers after Randomize, and bytes for a key: one on each line }
function Chance(const Data: RawByteString): RawByteString;
var
  Id: TGUID;
  Bytes: RawByteString;
  I: Integer;
begin
  CreateGUID(Id);
  Randomize;
  Result := GUIDToString(Id) + #10 + Format('%d %d'#10, [Random(MaxInt), Random(MaxInt)]);
  Bytes := RandomBytes(100);
  for I := 1 to Length(Bytes) do
    Result := Result + IntToHex(Ord(Bytes[I]), 2);
end;

begin
  { Functions with bytes may be there as well. }
  Provide('echo', Echo);
  Provide('ask', Ask);
  Provide('askmuch', AskMuch);
  Provide('chance', Chance);
  ProvideAlbum(TAlbum.Create);
  Serve;
end.
