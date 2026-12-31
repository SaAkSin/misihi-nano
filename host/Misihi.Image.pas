{ The files of modules. QEMU loads the ELF file of an x86-64 module as it is. For ARM64
  the ELF file becomes an Image, the format in which Linux kernels are booted. }
unit Misihi.Image;

interface

uses
  SysUtils, Classes;

type
  EImageError = class(Exception);
  TModuleCpu = (mcX64, mcArm64);

const
  CpuNames: array[TModuleCpu] of string = ('x86_64', 'aarch64');

function LoadBytes(const FileName: string): RawByteString;
procedure SaveBytes(const FileName: string; const Bytes: RawByteString);
{ Which processor a module file is for. It may be an ELF file for x86-64 or an Image. }
function CpuOf(const Bytes: RawByteString): TModuleCpu;
{ 1 for the first modules. 2 can use KVM, and runs in every QEMU.
  3 takes a seed for its random numbers. }
function KernelOf(const Bytes: RawByteString): Integer;
{ The declarations of the functions, sorted, such as IPicture:0123456789abcdef; for each. ''
  for a module without any. See Misihi.Stubs }
function InterfacesOf(const Bytes: RawByteString): string;
{ The same for the callbacks that the module was built for }
function CallbacksOf(const Bytes: RawByteString): string;
{ The header of the Image takes the place of the ELF header. The program headers stay,
  because the kernel reads the access rights of its own pages there. }
function Arm64Image(const Elf: RawByteString): RawByteString;

implementation

const
  Base = $400000;
  HeaderSize = 64;
  ProgramHeaderSize = 56;
  { The entry is in a note of the kernel: sizes 7 and 8, type 1, 'misihi' }
  Note: RawByteString = #7#0#0#0#8#0#0#0#1#0#0#0'misihi'#0#0;

function LoadBytes(const FileName: string): RawByteString;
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

function MarksOf(const Bytes, Mark: RawByteString): string;
var
  List: TStringList;
  I, From, Digits: Integer;
begin
  List := TStringList.Create;
  try
    { The compiler may have the same text twice. }
    List.Sorted := True;
    List.Duplicates := dupIgnore;
    List.UseLocale := False;
    List.LineBreak := '';
    I := Pos(Mark, Bytes);
    while I > 0 do
    begin
      Inc(I, Length(Mark));
      From := I;
      while (I <= Length(Bytes)) and (Bytes[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do Inc(I);
      if (I > From) and (Copy(Bytes, I, 1) = ':') then
      begin
        Inc(I);
        Digits := I;
        while (I <= Length(Bytes)) and (Bytes[I] in ['0'..'9', 'a'..'f']) do Inc(I);
        if (I - Digits = 16) and (Copy(Bytes, I, 1) = ';') then
          List.Add(Copy(Bytes, From, I - From + 1));
      end;
      I := Pos(Mark, Bytes, I);
    end;
    Result := List.Text;
  finally
    List.Free;
  end;
end;

function InterfacesOf(const Bytes: RawByteString): string;
begin
  Result := MarksOf(Bytes, 'misihi.interface=');
end;

function CallbacksOf(const Bytes: RawByteString): string;
begin
  Result := MarksOf(Bytes, 'misihi.callback=');
end;

function KernelOf(const Bytes: RawByteString): Integer;
const
  Mark = 'misihi.kernel=';
var
  I: Integer;
begin
  Result := 0;
  I := Pos(RawByteString(Mark), Bytes);
  if I > 0 then
  begin
    Inc(I, Length(Mark));
    while (I <= Length(Bytes)) and (Bytes[I] in ['0'..'9']) and (Result < 1000) do
    begin
      Result := Result * 10 + Ord(Bytes[I]) - 48;
      Inc(I);
    end;
  end;
  if Result = 0 then
    Result := 1;
end;

procedure SaveBytes(const FileName: string; const Bytes: RawByteString);
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(FileName, fmCreate);
  try
    if Bytes <> '' then
      Stream.WriteBuffer(Bytes[1], Length(Bytes));
  finally
    Stream.Free;
  end;
end;

{ Offsets count from 0, as in the descriptions of the formats. }
function Number(const Bytes: RawByteString; Offset: Int64; Size: Integer): Int64;
var
  I: Integer;
begin
  if (Offset < 0) or (Offset > Length(Bytes) - Size) then
    raise EImageError.Create('The module file is cut off.');
  Result := 0;
  for I := Size - 1 downto 0 do
    Result := (Result shl 8) or Ord(Bytes[Offset + I + 1]);
end;

procedure PutNumber(var Bytes: RawByteString; Offset, Value: Int64; Size: Integer);
var
  I: Integer;
begin
  for I := 0 to Size - 1 do
  begin
    Bytes[Offset + I + 1] := AnsiChar(Value and $FF);
    Value := Value shr 8;
  end;
end;

function IsElf(const Bytes: RawByteString; Machine: Integer): Boolean;
begin
  Result := (Length(Bytes) >= HeaderSize) and (Copy(Bytes, 1, 4) = #$7F'ELF') and
    (Number(Bytes, 18, 2) = Machine);
end;

function CpuOf(const Bytes: RawByteString): TModuleCpu;
begin
  if IsElf(Bytes, 62) then
    Result := mcX64
  else if Copy(Bytes, 57, 4) = 'ARM'#$64 then
    Result := mcArm64
  else if IsElf(Bytes, 183) then
    raise EImageError.Create('An ARM64 module has to be made into an Image first.')
  else
    raise EImageError.Create('This is not a module of misihi-nano.');
end;

function Arm64Image(const Elf: RawByteString): RawByteString;
var
  I, Count, At: Integer;
  Header, Offset, Address, FileSize, MemSize, Size, Total, Entry: Int64;
begin
  if not IsElf(Elf, 183) then
    raise EImageError.Create('This is not an ELF file for ARM64.');
  if Number(Elf, 32, 8) <> HeaderSize then
    raise EImageError.Create('The program headers are not behind the ELF header.');
  Count := Number(Elf, 56, 2);
  Result := '';
  Size := 0;
  Total := 0;
  for I := 0 to Count - 1 do
  begin
    Header := HeaderSize + I * ProgramHeaderSize;
    if Number(Elf, Header, 4) <> 1 then Continue;
    Offset := Number(Elf, Header + 8, 8);
    Address := Number(Elf, Header + 16, 8) - Base;
    FileSize := Number(Elf, Header + 32, 8);
    MemSize := Number(Elf, Header + 40, 8);
    if (Address < Size) or (Address > MaxInt) or (MemSize > MaxInt) or (FileSize > MemSize) or
      (Offset < 0) or (Offset > Length(Elf) - FileSize) then
      raise EImageError.Create('The segments of the module cannot be loaded.');
    if (Size = 0) and ((Address <> 0) or (Offset <> 0)) then
      raise EImageError.Create('The module does not begin at $400000.');
    { What lies between two segments is zero. }
    Result := Result + StringOfChar(#0, Address - Size) + Copy(Elf, Offset + 1, FileSize);
    Size := Address + FileSize;
    Total := Address + MemSize;
  end;
  At := Pos(Note, Result);
  if At = 0 then
    raise EImageError.Create('The kernel is not in the module.');
  Entry := Number(Result, At - 1 + Length(Note), 8) - Base;
  if (Entry < HeaderSize) or (Entry >= Size) or (Entry and 3 <> 0) then
    raise EImageError.Create('The entry of the module is wrong.');
  FillChar(Result[1], HeaderSize, 0);
  PutNumber(Result, 0, $14000000 or (Entry shr 2), 4);  { a branch to the entry }
  PutNumber(Result, 8, $200000, 8);                     { where it is loaded in memory }
  PutNumber(Result, 16, Total, 8);
  PutNumber(Result, 24, $A, 8);                         { little endian, pages of 4 KB }
  PutNumber(Result, 32, Count, 8);                      { for the kernel }
  PutNumber(Result, 56, $644D5241, 4);
end;

end.
