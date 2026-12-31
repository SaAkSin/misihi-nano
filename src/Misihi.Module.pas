{ What a module uses: it serves functions by name over the channel. The same
  code runs in a machine of misihi-nano and as a process that has file 3 open.

  A request:  length (4 bytes, little endian), length of the name (1), name, data
  An answer:  length (4), 0 for a result or 1 for an error (1), data }
unit Misihi.Module;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  TModuleFunction = function(const Data: RawByteString): RawByteString;

{ Names that start with misihi. are for the host: misihi.functions answers with the names
  of all functions, one on each line. }
procedure Provide(const Name: string; Func: TModuleFunction);
{ Answers until the caller goes }
procedure Serve;

implementation

uses
  Misihi.Kernel, BaseUnix;

const
  Channel = 3;
  MaxMessage = 64 * 1024 * 1024;

var
  Names: array of string;
  Funcs: array of TModuleFunction;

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

function Call(const Name: string; const Data: RawByteString): RawByteString;
var
  I: Integer;
begin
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
  while ReadAll(@Size, 4) do
  begin
    Size := LEtoN(Size);
    if (Size < 1) or (Size > MaxMessage) then Halt(3);
    SetLength(Body, Size);
    if not ReadAll(@Body[1], Size) then Break;
    Status := #0;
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
