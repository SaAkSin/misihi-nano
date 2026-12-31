{ Values as bytes, for the units that Misihi.Stubs makes. Applications and modules both use it.

  Numbers are little endian. A text or a list has its count before it, in 4 bytes. Data for a
  function begins with the identity of the declaration that it was packed for, so that nothing is
  read as something else. }
unit Misihi.Data;

{$ifdef FPC}{$mode delphi}{$H+}{$endif}

interface

uses
  SysUtils;

type
  { The bytes are not what the declaration says. }
  EModuleData = class(Exception);
  { The caller was made for another declaration. The function has not run. }
  EModuleInterface = class(EModuleData);

  TDataWriter = record
  private
    FData: RawByteString;
    FSize: SizeInt;
    procedure Put(const Value; Count: SizeInt);
  public
    { Identity is 0 for an answer, which has none. }
    procedure Start(Identity: QWord = 0);
    procedure PutByte(Value: Byte);
    procedure PutWord(Value: Word);
    procedure PutLong(Value: LongWord);
    procedure PutInt64(Value: Int64);
    procedure PutUInt64(Value: QWord);
    procedure PutBoolean(Value: Boolean);
    procedure PutSingle(Value: Single);
    procedure PutDouble(Value: Double);
    procedure PutCurrency(Value: Currency);
    procedure PutText(const Value: RawByteString);
    procedure PutBytes(const Value: TBytes);
    procedure PutCount(Value: SizeInt);
    { All of it. The writer is empty after that. }
    function Take: RawByteString;
  end;

  { Every function raises EModuleData instead of reading beyond the end. }
  TDataReader = record
  private
    FData: RawByteString;
    FPos: SizeInt;
    procedure Get(out Value; Count: SizeInt);
    function Left: SizeInt;
  public
    procedure Start(const Data: RawByteString; Identity: QWord = 0);
    function GetByte: Byte;
    function GetWord: Word;
    function GetLong: LongWord;
    function GetInt64: Int64;
    function GetUInt64: QWord;
    function GetBoolean: Boolean;
    function GetSingle: Single;
    function GetDouble: Double;
    function GetCurrency: Currency;
    function GetText: RawByteString;
    function GetUtf8: UTF8String;
    function GetBytes: TBytes;
    { The index of a value of an enumeration that has Count of them }
    function GetIndex(Count: LongWord): LongWord;
    { Of a list, whose items have a byte at least }
    function GetCount: SizeInt;
    { Nothing may be left. }
    procedure Done;
  end;

implementation

const
  { Of a whole message }
  MaxSize = 64 * 1024 * 1024;

procedure Wrong;
begin
  raise EModuleData.Create('The data is not what the declaration of the module says.');
end;

{ TDataWriter }

procedure TDataWriter.Start(Identity: QWord);
begin
  FData := '';
  FSize := 0;
  if Identity <> 0 then
    PutUInt64(Identity);
end;

procedure TDataWriter.Put(const Value; Count: SizeInt);
var
  Room: SizeInt;
begin
  if Count = 0 then Exit;
  if Count > MaxSize - FSize then
    raise EModuleData.Create('The data for the module is too large.');
  if FSize + Count > Length(FData) then
  begin
    { Twice as much, so that lists do not copy everything for each item }
    Room := Length(FData) * 2;
    if Room < FSize + Count then
      Room := FSize + Count;
    SetLength(FData, Room);
  end;
  Move(Value, FData[FSize + 1], Count);
  Inc(FSize, Count);
end;

procedure TDataWriter.PutByte(Value: Byte);
begin
  Put(Value, 1);
end;

procedure TDataWriter.PutWord(Value: Word);
begin
  Value := NtoLE(Value);
  Put(Value, 2);
end;

procedure TDataWriter.PutLong(Value: LongWord);
begin
  Value := NtoLE(Value);
  Put(Value, 4);
end;

procedure TDataWriter.PutInt64(Value: Int64);
begin
  Value := NtoLE(Value);
  Put(Value, 8);
end;

procedure TDataWriter.PutUInt64(Value: QWord);
begin
  Value := NtoLE(Value);
  Put(Value, 8);
end;

procedure TDataWriter.PutBoolean(Value: Boolean);
begin
  PutByte(Ord(Value));
end;

procedure TDataWriter.PutSingle(Value: Single);
var
  Bits: LongWord;
begin
  Move(Value, Bits, 4);
  PutLong(Bits);
end;

procedure TDataWriter.PutDouble(Value: Double);
var
  Bits: QWord;
begin
  Move(Value, Bits, 8);
  PutUInt64(Bits);
end;

procedure TDataWriter.PutCurrency(Value: Currency);
var
  Bits: Int64;
begin
  Move(Value, Bits, 8);
  PutInt64(Bits);
end;

procedure TDataWriter.PutCount(Value: SizeInt);
begin
  if Value > MaxSize then
    raise EModuleData.Create('The data for the module is too large.');
  PutLong(LongWord(Value));
end;

procedure TDataWriter.PutText(const Value: RawByteString);
begin
  PutCount(Length(Value));
  if Value <> '' then
    Put(Value[1], Length(Value));
end;

procedure TDataWriter.PutBytes(const Value: TBytes);
begin
  PutCount(Length(Value));
  if Length(Value) > 0 then
    Put(Value[0], Length(Value));
end;

function TDataWriter.Take: RawByteString;
begin
  SetLength(FData, FSize);
  Result := FData;
  FData := '';
  FSize := 0;
end;

{ TDataReader }

procedure TDataReader.Start(const Data: RawByteString; Identity: QWord);
begin
  FData := Data;
  FPos := 0;
  if Identity = 0 then Exit;
  if (Left < 8) or (GetUInt64 <> Identity) then
    raise EModuleInterface.Create('The caller was built for another declaration of this module. ' +
      'Build it again with the stub of the module.');
end;

function TDataReader.Left: SizeInt;
begin
  Result := Length(FData) - FPos;
end;

procedure TDataReader.Get(out Value; Count: SizeInt);
begin
  if Count > Left then Wrong;
  if Count > 0 then
    Move(FData[FPos + 1], Value, Count);
  Inc(FPos, Count);
end;

function TDataReader.GetByte: Byte;
begin
  Get(Result, 1);
end;

function TDataReader.GetWord: Word;
begin
  Get(Result, 2);
  Result := LEtoN(Result);
end;

function TDataReader.GetLong: LongWord;
begin
  Get(Result, 4);
  Result := LEtoN(Result);
end;

function TDataReader.GetInt64: Int64;
begin
  Get(Result, 8);
  Result := LEtoN(Result);
end;

function TDataReader.GetUInt64: QWord;
begin
  Get(Result, 8);
  Result := LEtoN(Result);
end;

function TDataReader.GetBoolean: Boolean;
begin
  Result := GetIndex(2) = 1;
end;

function TDataReader.GetSingle: Single;
var
  Bits: LongWord;
begin
  Bits := GetLong;
  Move(Bits, Result, 4);
end;

function TDataReader.GetDouble: Double;
var
  Bits: QWord;
begin
  Bits := GetUInt64;
  Move(Bits, Result, 8);
end;

function TDataReader.GetCurrency: Currency;
var
  Bits: Int64;
begin
  Bits := GetInt64;
  Move(Bits, Result, 8);
end;

function TDataReader.GetIndex(Count: LongWord): LongWord;
begin
  { Up to 256 values take one byte. The writer that is made from the declaration does the same. }
  if Count <= 256 then
    Result := GetByte
  else
    Result := GetLong;
  if Result >= Count then Wrong;
end;

function TDataReader.GetCount: SizeInt;
var
  Count: LongWord;
begin
  Count := GetLong;
  if Count > Left then Wrong;
  Result := Count;
end;

function TDataReader.GetText: RawByteString;
begin
  SetLength(Result, GetCount);
  if Result <> '' then
    Get(Result[1], Length(Result));
end;

function TDataReader.GetUtf8: UTF8String;
begin
  SetLength(Result, GetCount);
  if Result <> '' then
    Get(Result[1], Length(Result));
end;

function TDataReader.GetBytes: TBytes;
begin
  SetLength(Result, GetCount);
  if Length(Result) > 0 then
    Get(Result[0], Length(Result));
end;

procedure TDataReader.Done;
begin
  if Left <> 0 then Wrong;
  FData := '';
end;

end.
