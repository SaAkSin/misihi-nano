{ What a module uses: it serves functions by name over the channel. The same
  code runs in a machine of misihi-nano and as a process that has file 3 open.

  A request:  length (4 bytes, little endian), length of the name (1), name, data
  An answer:  length (4), 0 for a result or 1 for an error (1), data
  Before it:  length (4), 2 (1), how much is done in percent (1). Any number of them, but only
              after the host has called misihi.progress, as an older one does not know them
  Or:         length (4), 3 (1), a place in the source (8), a count (4). The host answers with
              length (4) and the bytes. Only after it has called misihi.source with the size of
              the source (8), which is for the next call }
unit Misihi.Module;

{$mode objfpc}{$H+}
{ What comes from outside must not reach other memory. }
{$R+}{$Q+}

interface

uses
  SysUtils;

type
  TModuleFunction = function(const Data: RawByteString): RawByteString;

{ Names that start with misihi. are for the host: misihi.functions answers with the names
  of all functions, one on each line. }
procedure Provide(const Name: string; Func: TModuleFunction);
{ For the units that Misihi.Stubs makes: which declaration the functions have, such as
  misihi.interface=IPicture:0123456789abcdef; misihi.interfaces answers with all of them. The
  host finds this text in the file of the module, before it starts it. }
procedure ProvideInterface(const Mark: string);
{ For a function that takes long: tells the caller how much is done, from 0 to 100. It costs
  nothing when nobody asks or when the number is the same as before. }
procedure Report(Percent: Integer);
{ The source is data of any size that stays with the caller. A function reads from it what it
  needs, in any order, so that it need not fit into the memory. The size is -1 for a call
  without a source. Offset begins with 0. }
function SourceSize: Int64;
procedure ReadSource(Offset: Int64; out Buffer; Count: Integer);
{ Answers until the caller goes }
procedure Serve;

implementation

uses
  Misihi.Kernel, BaseUnix;

const
  Channel = 3;
  MaxMessage = 64 * 1024 * 1024;
  MaxPart = 1024 * 1024;

var
  Names: array of string;
  Funcs: array of TModuleFunction;
  Interfaces: string;
  { Whether the host knows what Report sends, and the last number of this call }
  Reports: Boolean;
  Reported: Integer;
  { That of this call, and of the next one }
  Source, NextSource: Int64;

procedure ProvideInterface(const Mark: string);
begin
  if Interfaces <> '' then Interfaces := Interfaces + #10;
  Interfaces := Interfaces + Mark;
end;

procedure Provide(const Name: string; Func: TModuleFunction);
begin
  SetLength(Names, Length(Names) + 1);
  SetLength(Funcs, Length(Names));
  Names[High(Names)] := Name;
  Funcs[High(Names)] := Func;
end;

function ReadAll(P: PByte; Count: SizeInt): Boolean;
var
  N: SizeInt;
begin
  while Count > 0 do
  begin
    N := FpRead(Channel, P^, Count);
    if N <= 0 then Exit(False);
    Inc(P, N);
    Dec(Count, N);
  end;
  Result := True;
end;

procedure WriteAll(P: PByte; Count: SizeInt);
var
  N: SizeInt;
begin
  while Count > 0 do
  begin
    N := FpWrite(Channel, P^, Count);
    if N <= 0 then Halt(2);
    Inc(P, N);
    Dec(Count, N);
  end;
end;

procedure Report(Percent: Integer);
var
  Message: packed record
    Size: LongWord;
    Status, Percent: Byte;
  end;
begin
  if Percent > 100 then Percent := 100;
  if not Reports or (Percent <= Reported) then Exit;
  Reported := Percent;
  Message.Size := NtoLE(LongWord(2));
  Message.Status := 2;
  Message.Percent := Percent;
  WriteAll(@Message, SizeOf(Message));
end;

function SourceSize: Int64;
begin
  Result := Source;
end;

procedure ReadSource(Offset: Int64; out Buffer; Count: Integer);
var
  Message: packed record
    Size: LongWord;
    Status: Byte;
    Offset: Int64;
    Count: LongWord;
  end;
  P: PByte;
  N: Integer;
  Size: LongWord;
begin
  if (Offset < 0) or (Count < 0) or (Source < 0) or (Offset > Source - Count) then
    raise ERangeError.Create('The source has no such part.');
  P := @Buffer;
  while Count > 0 do
  begin
    N := Count;
    if N > MaxPart then N := MaxPart;
    Message.Size := NtoLE(LongWord(13));
    Message.Status := 3;
    Message.Offset := NtoLE(Offset);
    Message.Count := NtoLE(LongWord(N));
    WriteAll(@Message, SizeOf(Message));
    { After anything else nobody knows what comes next. }
    if not ReadAll(@Size, 4) or (LEtoN(Size) <> LongWord(N)) or not ReadAll(P, N) then Halt(4);
    Inc(P, N);
    Inc(Offset, N);
    Dec(Count, N);
  end;
end;

function Call(const Name: string; const Data: RawByteString): RawByteString;
var
  I: Integer;
begin
  if Name = 'misihi.progress' then
  begin
    Reports := True;
    Exit('');
  end;
  if Name = 'misihi.source' then
  begin
    if Length(Data) <> 8 then
      raise ERangeError.Create('The size of the source is wrong.');
    Move(Data[1], NextSource, 8);
    NextSource := LEtoN(NextSource);
    Exit('');
  end;
  if Name = 'misihi.functions' then
  begin
    Result := '';
    for I := 0 to High(Names) do
    begin
      if I > 0 then Result := Result + #10;
      Result := Result + Names[I];
    end;
    Exit;
  end;
  if Name = 'misihi.interfaces' then Exit(Interfaces);
  for I := 0 to High(Names) do
    if Names[I] = Name then Exit(Funcs[I](Data));
  raise Exception.Create('There is no function ' + Name + '.');
end;

procedure Serve;
var
  Size: LongWord;
  Body, Answer: RawByteString;
  Status: Char;
begin
  NextSource := -1;
  while ReadAll(@Size, 4) do
  begin
    Size := LEtoN(Size);
    if (Size < 1) or (Size > MaxMessage) then Halt(3);
    SetLength(Body, Size);
    if not ReadAll(@Body[1], Size) then Break;
    Status := #0;
    Reported := -1;
    Source := NextSource;
    NextSource := -1;
    try
      Answer := Call(Copy(Body, 2, Ord(Body[1])), Copy(Body, 2 + Ord(Body[1]), MaxInt));
    except
      on E: Exception do
      begin
        Status := #1;
        Answer := E.ClassName + ': ' + E.Message;
      end;
    end;
    Size := NtoLE(LongWord(Length(Answer) + 1));
    Body := '';
    WriteAll(@Size, 4);
    WriteAll(@Status, 1);
    if Answer <> '' then WriteAll(@Answer[1], Length(Answer));
    Answer := '';
  end;
end;

end.
