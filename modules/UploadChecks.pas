{ Looks at a file that somebody has uploaded: what it really is, whether it is whole, and
  whether it has something in it that such a file should not have.

  It is meant to run in the module Upload, because whoever has made the file may have made it
  to break programs that read it. Nothing here needs the module, so the tests call it directly.

  This is no virus scanner. A file that passes has the form that it says, and none of the parts
  that are listed at the constants rs... below. }
unit UploadChecks;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

const
  { Why a file is refused }
  rsEmpty = 'empty';
  { None of the types that are known here }
  rsUnsupported = 'unsupported';
  { It ends too early, or its parts do not fit together. }
  rsBroken = 'broken';
  { Another file hides behind the end. }
  rsHidden = 'hidden_data';
  { A picture with too many pixels, or an archive that grows too large }
  rsTooLarge = 'too_large';
  { It has a password, so nobody can look into it. }
  rsEncrypted = 'encrypted';
  { Macros, scripts, programs, attached files, or a template from another computer }
  rsActive = 'active_content';
  { A name in an archive that leads out of the folder, a link, or a name that is there twice }
  rsBadName = 'bad_name';

  MaxPixels = 100 * 1000 * 1000;
  MaxUnpacked = 256 * 1024 * 1024;
  MaxEntries = 10000;

type
  TCheckProgress = procedure(Percent: Integer);

(* The answer is JSON:

    {"ok": true, "type": "image/png", "extension": "png", "width": 800, "height": 600}
    {"ok": false, "reason": "broken", "detail": "The picture ends too early.", "type": "image/png"}

  Name is what the visitor calls the file. It only says which kind of text a text is. *)
function CheckUpload(const Name: string; const Data: RawByteString;
  Progress: TCheckProgress = nil): string;

implementation

uses
  Classes, fpjson, paszlib;

type
  ERefused = class(Exception)
    Reason: string;
    constructor Create(const AReason, Detail: string);
  end;

  TSink = procedure(P: PByte; Count: Integer) of object;

  TChecker = class
  private
    FName: string;
    FData: RawByteString;
    FSize: Integer;
    FProgress: TCheckProgress;
    FReport: TJSONObject;
    { Bytes that all streams have made }
    FUnpacked: Int64;
    { What the sinks collect }
    FCount: Int64;
    FCrc: LongWord;
    FText: RawByteString;
    FKeepText: Boolean;
    FLooksForDoctype: Boolean;
    procedure Told(At: Integer);
    procedure Need(At, Count: Int64);
    function U16(At: Int64): LongWord;
    function U32(At: Int64): LongWord;
    function Big16(At: Int64): LongWord;
    function Big32(At: Int64): LongWord;
    function Starts(const Text: RawByteString; At: Int64 = 1): Boolean;
    procedure IsA(const Kind, Extension: string);
    procedure Picture(Width, Height: Int64);
    { At is the first byte behind the end of the file as its format says. }
    procedure CheckRest(At: Int64);
    function Unpack(At, Count: Integer; IsRaw: Boolean; Sink: TSink; out Used: Integer): Boolean;
    procedure CountBytes(P: PByte; Count: Integer);
    procedure TakePart(P: PByte; Count: Integer);
    procedure TakeNames(P: PByte; Count: Integer);
    procedure CheckPng;
    procedure CheckJpeg;
    procedure CheckGif;
    procedure CheckBmp;
    procedure CheckWebp;
    procedure CheckPdf;
    procedure CheckZip;
    procedure CheckRelations(const Text: string);
    function CheckText: Boolean;
  public
    constructor Create(const Name: string; const Data: RawByteString; Progress: TCheckProgress);
    destructor Destroy; override;
    function Run: string;
  end;

constructor ERefused.Create(const AReason, Detail: string);
begin
  inherited Create(Detail);
  Reason := AReason;
end;

procedure Refuse(const Reason, Detail: string);
begin
  raise ERefused.Create(Reason, Detail);
end;

constructor TChecker.Create(const Name: string; const Data: RawByteString; Progress: TCheckProgress);
begin
  inherited Create;
  FName := Name;
  FData := Data;
  FSize := Length(Data);
  FProgress := Progress;
  FReport := TJSONObject.Create;
end;

destructor TChecker.Destroy;
begin
  FReport.Free;
  inherited Destroy;
end;

procedure TChecker.Told(At: Integer);
begin
  if FProgress <> nil then
    FProgress(Int64(At) * 100 div FSize);
end;

procedure TChecker.Need(At, Count: Int64);
begin
  if (At < 1) or (Count < 0) or (At + Count - 1 > FSize) then
    Refuse(rsBroken, 'The file ends too early.');
end;

function TChecker.U16(At: Int64): LongWord;
begin
  Need(At, 2);
  Result := Ord(FData[At]) or Ord(FData[At + 1]) shl 8;
end;

function TChecker.U32(At: Int64): LongWord;
begin
  Result := U16(At) or U16(At + 2) shl 16;
end;

function TChecker.Big16(At: Int64): LongWord;
begin
  Need(At, 2);
  Result := Ord(FData[At]) shl 8 or Ord(FData[At + 1]);
end;

function TChecker.Big32(At: Int64): LongWord;
begin
  Result := Big16(At) shl 16 or Big16(At + 2);
end;

function TChecker.Starts(const Text: RawByteString; At: Int64): Boolean;
begin
  Result := (At >= 1) and (At + Length(Text) - 1 <= FSize) and
    CompareMem(@FData[At], @Text[1], Length(Text));
end;

procedure TChecker.IsA(const Kind, Extension: string);
begin
  FReport.Strings['type'] := Kind;
  FReport.Strings['extension'] := Extension;
end;

procedure TChecker.Picture(Width, Height: Int64);
begin
  if (Width < 1) or (Height < 1) then
    Refuse(rsBroken, 'The picture has no size.');
  FReport.Add('width', Width);
  FReport.Add('height', Height);
  if Width * Height > MaxPixels then
    Refuse(rsTooLarge, Format('The picture has %d x %d pixels.', [Width, Height]));
end;

{ Phones put things of their own behind a picture, so not everything there is wrong. But it may
  not be a file that another program would take this one for. }
procedure TChecker.CheckRest(At: Int64);
var
  I: Integer;
  Low: string;
begin
  for I := At to FSize do
    case FData[I] of
      'P': if Starts('PK'#5#6, I) or Starts('PK'#1#2, I) then
          Refuse(rsHidden, 'There is an archive behind the end of the file.');
      '%': if Starts('%PDF-', I) then
          Refuse(rsHidden, 'There is a PDF behind the end of the file.');
      '<':
        begin
          Low := LowerCase(Copy(FData, I, 9));
          if (Copy(Low, 1, 5) = '<?php') or (Copy(Low, 1, 7) = '<script') or
            (Copy(Low, 1, 5) = '<html') or (Low = '<!doctype') then
            Refuse(rsHidden, 'There is a script behind the end of the file.');
        end;
    end;
end;

{ Returns False when there is something wrong with the packed bytes. Raises ERefused for too many
  bytes. IsRaw: as in a zip file, without the head of zlib }
function TChecker.Unpack(At, Count: Integer; IsRaw: Boolean; Sink: TSink; out Used: Integer): Boolean;
var
  Stream: TZStream;
  Room: array of Byte;
  Bits, Code, Made: Integer;
begin
  Used := 0;
  if Count < 1 then Exit(False);
  Need(At, Count);
  FillChar(Stream, SizeOf(Stream), 0);
  Bits := 15;
  if IsRaw then Bits := -15;
  if inflateInit2(Stream, Bits) <> Z_OK then
    raise EOutOfMemory.Create('There is no memory to unpack the file.');
  try
    SetLength(Room, 65536);
    Stream.next_in := @FData[At];
    Stream.avail_in := Count;
    repeat
      Stream.next_out := @Room[0];
      Stream.avail_out := Length(Room);
      Code := inflate(Stream, Z_NO_FLUSH);
      Made := Length(Room) - Integer(Stream.avail_out);
      Inc(FUnpacked, Made);
      if FUnpacked > MaxUnpacked then
        Refuse(rsTooLarge, Format('The file unpacks to more than %d MB.', [MaxUnpacked div (1024 * 1024)]));
      if Made > 0 then
        Sink(@Room[0], Made);
      Told(At + Count - Integer(Stream.avail_in) - 1);
    until (Code <> Z_OK) or (Made = 0) and (Stream.avail_in = 0);
    Result := Code = Z_STREAM_END;
    Used := Count - Integer(Stream.avail_in);
  finally
    inflateEnd(Stream);
  end;
end;

procedure TChecker.CountBytes(P: PByte; Count: Integer);
begin
  Inc(FCount, Count);
end;

{ PNG }

procedure TChecker.CheckPng;
const
  Channels: array[0..6] of Integer = (1, 0, 3, 1, 2, 0, 4);
  { Interlaced pictures are seven small ones: where each starts, and its steps }
  FirstX: array[1..7] of Integer = (0, 4, 0, 2, 0, 1, 0);
  FirstY: array[1..7] of Integer = (0, 0, 4, 0, 2, 0, 1);
  StepX: array[1..7] of Integer = (8, 8, 4, 4, 2, 2, 1);
  StepY: array[1..7] of Integer = (8, 8, 8, 4, 4, 2, 2);
var
  At, Size: Int64;
  Kind, Packed_, Whole: RawByteString;
  Width, Height, Wanted: Int64;
  Depth, Colour, Filled, Used, I: Integer;
  Interlaced: Boolean;
  Pieces: array of record At, Size: Integer; end;

  function Bytes(W, H: Int64): Int64;
  begin
    Result := 0;
    if (W > 0) and (H > 0) then
      Result := H * (1 + (W * Channels[Colour] * Depth + 7) div 8);
  end;

begin
  IsA('image/png', 'png');
  At := 9;
  Width := 0;
  Pieces := nil;
  Filled := 0;
  repeat
    Size := Big32(At);
    Need(At, Size + 12);
    Kind := Copy(FData, At + 4, 4);
    if crc32(crc32(0, nil, 0), @FData[At + 4], Size + 4) <> Big32(At + 8 + Size) then
      Refuse(rsBroken, 'A part of the picture has changed.');
    if (Width = 0) <> (Kind = 'IHDR') then
      Refuse(rsBroken, 'The parts of the picture are not in order.');
    if Kind = 'IHDR' then
    begin
      if Size <> 13 then
        Refuse(rsBroken, 'The head of the picture is wrong.');
      Width := Big32(At + 8);
      Height := Big32(At + 12);
      Depth := Ord(FData[At + 16]);
      Colour := Ord(FData[At + 17]);
      Interlaced := FData[At + 20] = #1;
      if (Colour > 6) or (Channels[Colour] = 0) or not (Depth in [1, 2, 4, 8, 16]) or
        (FData[At + 18] <> #0) or (FData[At + 19] <> #0) or (FData[At + 20] > #1) then
        Refuse(rsBroken, 'The head of the picture is wrong.');
      Picture(Width, Height);
    end
    else if Kind = 'IDAT' then
    begin
      if Filled = Length(Pieces) then
        SetLength(Pieces, Filled * 2 + 16);
      Pieces[Filled].At := At + 8;
      Pieces[Filled].Size := Size;
      Inc(Filled);
    end;
    Inc(At, Size + 12);
  until Kind = 'IEND';
  { The picture is one stream in several parts. }
  Size := 0;
  for I := 0 to Filled - 1 do
    Inc(Size, Pieces[I].Size);
  SetLength(Packed_, Size);
  Size := 0;
  for I := 0 to Filled - 1 do
  begin
    if Pieces[I].Size > 0 then
      Move(FData[Pieces[I].At], Packed_[Size + 1], Pieces[I].Size);
    Inc(Size, Pieces[I].Size);
  end;
  Wanted := 0;
  if Interlaced then
    for I := 1 to 7 do
      Inc(Wanted, Bytes((Width - FirstX[I] + StepX[I] - 1) div StepX[I],
        (Height - FirstY[I] + StepY[I] - 1) div StepY[I]))
  else
    Wanted := Bytes(Width, Height);
  if Wanted > MaxUnpacked then
    Refuse(rsTooLarge, 'The picture is too large.');
  Whole := FData;
  FData := Packed_;
  try
    FCount := 0;
    if not Unpack(1, Length(Packed_), False, @CountBytes, Used) or (FCount <> Wanted) then
      Refuse(rsBroken, 'The pixels of the picture cannot be read.');
  finally
    FData := Whole;
  end;
  CheckRest(At);
end;

{ JPEG. It looks at the parts, and does not compute the pixels. }

procedure TChecker.CheckJpeg;
var
  At, Size, I, Total: Integer;
  Mark: Byte;
  HasFrame, HasScan: Boolean;
begin
  IsA('image/jpeg', 'jpg');
  At := 3;
  HasFrame := False;
  HasScan := False;
  repeat
    Need(At, 2);
    if FData[At] <> #$FF then
      Refuse(rsBroken, 'The parts of the picture do not fit together.');
    Mark := Ord(FData[At + 1]);
    if Mark = $FF then
    begin
      Inc(At);
      Continue;
    end;
    Inc(At, 2);
    if Mark = $D9 then Break;
    if (Mark = $01) or (Mark in [$D0..$D7]) then Continue;
    if (Mark = $D8) or (Mark < $C0) then
      Refuse(rsBroken, 'The parts of the picture do not fit together.');
    Size := Big16(At);
    if Size < 2 then
      Refuse(rsBroken, 'The parts of the picture do not fit together.');
    Need(At, Size);
    case Mark of
      $C0..$C3, $C5..$C7, $C9..$CB, $CD..$CF:
        begin
          if (Size < 8) or HasFrame or (Size <> 8 + 3 * Ord(FData[At + 7])) or
            not (FData[At + 7] in [#1, #3, #4]) then
            Refuse(rsBroken, 'The head of the picture is wrong.');
          HasFrame := True;
          Picture(Big16(At + 5), Big16(At + 3));
        end;
      $C4:
        begin
          { Tables for the codes. Their sizes have led programs out of their memory before. }
          I := At + 2;
          while I < At + Size do
          begin
            if I + 17 > At + Size then
              Refuse(rsBroken, 'A table of the picture is wrong.');
            Total := 0;
            for Mark := 1 to 16 do
              Inc(Total, Ord(FData[I + Mark]));
            if (Total > 256) or (Ord(FData[I]) and $EC <> 0) then
              Refuse(rsBroken, 'A table of the picture is wrong.');
            Inc(I, 17 + Total);
          end;
          if I <> At + Size then
            Refuse(rsBroken, 'A table of the picture is wrong.');
        end;
      $DA:
        begin
          if not HasFrame then
            Refuse(rsBroken, 'The parts of the picture are not in order.');
          HasScan := True;
          Inc(At, Size);
          { The pixels go on until a mark that is no part of them. }
          while (At < FSize) and
            ((FData[At] <> #$FF) or (FData[At + 1] in [#0, #$D0..#$D7])) do
          begin
            Inc(At);
            if At and $FFFF = 0 then Told(At);
          end;
          Continue;
        end;
    end;
    Inc(At, Size);
  until False;
  if not HasScan then
    Refuse(rsBroken, 'The picture has no pixels.');
  CheckRest(At);
end;

{ GIF }

procedure TChecker.CheckGif;
var
  At: Integer;

  procedure SkipTable(Flags: Char);
  begin
    if Ord(Flags) and $80 <> 0 then
      Inc(At, 3 shl (Ord(Flags) and 7 + 1));
  end;

  procedure SkipBlocks;
  var
    Size: Integer;
  begin
    repeat
      Need(At, 1);
      Size := Ord(FData[At]);
      Inc(At, Size + 1);
    until Size = 0;
    Told(At);
  end;

var
  HasPicture: Boolean;
begin
  IsA('image/gif', 'gif');
  Need(1, 13);
  Picture(U16(7), U16(9));
  At := 14;
  SkipTable(FData[11]);
  HasPicture := False;
  repeat
    Need(At, 1);
    case FData[At] of
      #$21:
        begin
          Inc(At, 2);
          SkipBlocks;
        end;
      #$2C:
        begin
          Need(At, 11);
          HasPicture := True;
          Inc(At, 10);
          SkipTable(FData[At - 1]);
          Need(At, 1);
          if not (FData[At] in [#1..#11]) then
            Refuse(rsBroken, 'The pixels of the picture cannot be read.');
          Inc(At);
          SkipBlocks;
        end;
      #$3B: Break;
    else
      Refuse(rsBroken, 'The parts of the picture do not fit together.');
    end;
  until False;
  if not HasPicture then
    Refuse(rsBroken, 'The picture has no pixels.');
  CheckRest(At + 1);
end;

{ BMP }

procedure TChecker.CheckBmp;
var
  Head, Width, Height, Start, Line, Kind: Int64;
  Bits: Integer;
begin
  IsA('image/bmp', 'bmp');
  Start := U32(11);
  Head := U32(15);
  if not ((Head = 40) or (Head = 52) or (Head = 56) or (Head = 108) or (Head = 124)) then
    Refuse(rsUnsupported, 'This kind of BMP is not known.');
  Width := LongInt(U32(19));
  Height := Abs(Int64(LongInt(U32(23))));
  Bits := U16(29);
  Kind := U32(31);
  Picture(Width, Height);
  if not (Bits in [1, 4, 8, 16, 24, 32]) or (Kind > 6) or (Kind in [4, 5]) or (Start < 14 + Head) then
    Refuse(rsBroken, 'The head of the picture is wrong.');
  if (Kind = 1) or (Kind = 2) then
  begin
    { Packed, with its own size }
    Need(Start + 1, U32(35));
    CheckRest(Start + 1 + U32(35));
    Exit;
  end;
  Line := (Width * Bits + 31) div 32 * 4;
  Need(Start + 1, Line * Height);
  CheckRest(Start + 1 + Line * Height);
end;

{ WebP. Like JPEG, without the pixels }

procedure TChecker.CheckWebp;
var
  Stop, At, Size: Int64;
  Kind: RawByteString;
  HasPicture, HasSize: Boolean;
  Bits: LongWord;
begin
  IsA('image/webp', 'webp');
  Stop := 9 + Int64(U32(5));
  Need(1, Stop - 1);
  At := 13;
  HasPicture := False;
  HasSize := False;
  while At < Stop do
  begin
    Kind := Copy(FData, At, 4);
    Size := U32(At + 4);
    if At + 8 + Size > Stop then
      Refuse(rsBroken, 'The parts of the picture do not fit together.');
    if (Kind = 'VP8 ') or (Kind = 'VP8L') or (Kind = 'VP8X') then
    begin
      if Size < 10 then
        Refuse(rsBroken, 'The head of the picture is wrong.');
      if Kind = 'VP8X' then
      begin
        if At <> 13 then
          Refuse(rsBroken, 'The parts of the picture are not in order.');
        Picture(U32(At + 12) and $FFFFFF + 1, U32(At + 14) shr 8 + 1);
        HasSize := True;
      end
      else
      begin
        HasPicture := True;
        if Kind = 'VP8 ' then
        begin
          if Copy(FData, At + 11, 3) <> #$9D#$01#$2A then
            Refuse(rsBroken, 'The head of the picture is wrong.');
          if not HasSize then
            Picture(U16(At + 14) and $3FFF, U16(At + 16) and $3FFF);
        end
        else
        begin
          if FData[At + 8] <> #$2F then
            Refuse(rsBroken, 'The head of the picture is wrong.');
          Bits := U32(At + 9);
          if not HasSize then
            Picture(Bits and $3FFF + 1, Bits shr 14 and $3FFF + 1);
        end;
        HasSize := True;
      end;
    end
    else if Kind = 'ANMF' then
      HasPicture := True;
    Inc(At, 8 + Size + Size and 1);
  end;
  if not HasPicture or not HasSize then
    Refuse(rsBroken, 'The picture has no pixels.');
  CheckRest(Stop);
end;

{ PDF. Nobody can say for sure what a reader makes of a PDF that was made to deceive. So the
  names that start something are not allowed anywhere, also not in packed objects. }

const
  NameEnds = [#0..' ', '(', ')', '<', '>', '[', ']', '{', '}', '/', '%'];

{ The name that starts behind the slash at P^, with #4A as J }
function PdfName(P, Stop: PAnsiChar): string;
var
  Code: Integer;
begin
  Result := '';
  Inc(P);
  while (P < Stop) and not (P^ in NameEnds) and (Length(Result) < 32) do
  begin
    if (P^ = '#') and (P + 2 < Stop) and TryStrToInt('$' + P[1] + P[2], Code) then
    begin
      Result := Result + Chr(Code);
      Inc(P, 3);
      Continue;
    end;
    Result := Result + P^;
    Inc(P);
  end;
end;

procedure CheckName(const Name: string);
begin
  case Name of
    'JavaScript', 'XFA': Refuse(rsActive, 'The PDF has scripts.');
    'Launch': Refuse(rsActive, 'The PDF starts programs.');
    'EmbeddedFile', 'EmbeddedFiles': Refuse(rsActive, 'The PDF has other files in it.');
    'RichMedia': Refuse(rsActive, 'The PDF has a player in it.');
    'Encrypt': Refuse(rsEncrypted, 'The PDF is encrypted.');
  end;
end;

{ Of packed objects. A name may go on in the next part. }
procedure TChecker.TakeNames(P: PByte; Count: Integer);
var
  Text: RawByteString;
  I, Keep: Integer;
begin
  SetLength(Text, Length(FText) + Count);
  if FText <> '' then
    Move(FText[1], Text[1], Length(FText));
  Move(P^, Text[Length(FText) + 1], Count);
  Keep := Length(Text) + 1;
  for I := 1 to Length(Text) do
    if Text[I] = '/' then
    begin
      { 32 characters can be 96 with their numbers. }
      if I + 100 > Length(Text) then
      begin
        Keep := I;
        Break;
      end;
      CheckName(PdfName(@Text[I], PAnsiChar(@Text[1]) + Length(Text)));
    end;
  FText := Copy(Text, Keep, MaxInt);
end;

procedure TChecker.CheckPdf;
var
  I, At, Used, Last: Integer;
  Name: string;
  Stop: PAnsiChar;
  { Whether the object is one that has others in it, and whether they could be read }
  HasObjects, WasRead: Boolean;

  procedure EndObject;
  begin
    if HasObjects and not WasRead then
      Refuse(rsBroken, 'The PDF has objects that cannot be read.');
    HasObjects := False;
    WasRead := False;
  end;

begin
  IsA('application/pdf', 'pdf');
  Stop := PAnsiChar(@FData[1]) + FSize;
  HasObjects := False;
  WasRead := False;
  Last := 0;
  for I := 1 to FSize do
  begin
    if I and $FFFF = 0 then Told(I);
    case FData[I] of
      '/':
        begin
          Name := PdfName(@FData[I], Stop);
          CheckName(Name);
          if Name = 'ObjStm' then
            HasObjects := True;
        end;
      's':
        if HasObjects and Starts('stream', I) and ((I < 4) or not Starts('end', I - 3)) then
        begin
          At := I + 6;
          if Starts(#13#10, At) then Inc(At, 2)
          else if Starts(#10, At) or Starts(#13, At) then Inc(At);
          FText := '';
          if Unpack(At, FSize - At + 1, False, @TakeNames, Used) then
          begin
            WasRead := True;
            { The rest, with an end behind the last name }
            FText := FText + StringOfChar(' ', 128);
            for At := 1 to Length(FText) - 128 do
              if FText[At] = '/' then
                CheckName(PdfName(@FText[At], PAnsiChar(@FText[1]) + Length(FText)));
          end;
        end;
      'e': if Starts('endobj', I) then EndObject;
      '%': if Starts('%%EOF', I) then Last := I;
    end;
  end;
  EndObject;
  if (Last = 0) or (Last < FSize - 2048) or (Pos('startxref', FData) = 0) then
    Refuse(rsBroken, 'The PDF has no end.');
  CheckRest(Last + 5);
end;

{ Archives, and what Office and Hangul make of them }

{ Of one file in the archive: its size and sum, the marks of a document type, and the text
  if it is wanted }
procedure TChecker.TakePart(P: PByte; Count: Integer);
const
  Room = 16;
var
  I, Start: Integer;
  Text: RawByteString;
begin
  Inc(FCount, Count);
  FCrc := crc32(FCrc, PAnsiChar(P), Count);
  if FKeepText then
  begin
    if Length(FText) + Count > 4 * 1024 * 1024 then
      Refuse(rsTooLarge, 'A list in the document is too large.');
    I := Length(FText);
    SetLength(FText, I + Count);
    Move(P^, FText[I + 1], Count);
  end;
  if not FLooksForDoctype then Exit;
  { Without the zeros, UTF-16 looks like ASCII. FText has the last bytes of the part before. }
  Start := 0;
  if not FKeepText then
    Start := Length(FText);
  SetLength(Text, Start + Count);
  if Start > 0 then
    Move(FText[1], Text[1], Start);
  for I := 0 to Count - 1 do
    if P[I] <> 0 then
    begin
      Inc(Start);
      Text[Start] := AnsiChar(P[I]);
    end;
  SetLength(Text, Start);
  if (Pos('<!DOCTYPE', Text) > 0) or (Pos('<!ENTITY', Text) > 0) then
    Refuse(rsActive, 'The document defines entities.');
  if not FKeepText then
    FText := Copy(Text, Length(Text) - Room + 1, Room);
end;

{ The relations of an Office document: what it loads, and from where }
procedure TChecker.CheckRelations(const Text: string);
var
  Low, Tag, Number: string;
  Start, Stop, At, Code: Integer;
begin
  Low := LowerCase(StringReplace(Text, #0, '', [rfReplaceAll]));
  Start := Pos('<', Low);
  while Start > 0 do
  begin
    Stop := Pos('>', Low, Start);
    if Stop = 0 then Break;
    Tag := Copy(Low, Start, Stop - Start);
    { Letters can also be written as numbers. }
    At := Pos('&#', Tag);
    while At > 0 do
    begin
      Number := Copy(Tag, At + 2, Pos(';', Tag + ';', At) - At - 2);
      if (Number <> '') and (Number[1] = 'x') then
        Number[1] := '$';
      if TryStrToInt(Number, Code) and (Code > 31) and (Code < 127) then
      begin
        Delete(Tag, At, Pos(';', Tag + ';', At) - At + 1);
        Insert(LowerCase(Chr(Code)), Tag, At);
      end;
      At := Pos('&#', Tag, At + 1);
    end;
    if (Pos('external', Tag) > 0) and ((Pos('attachedtemplate', Tag) > 0) or
      (Pos('oleobject', Tag) > 0) or (Pos('subdocument', Tag) > 0) or (Pos('/frame', Tag) > 0)) then
      Refuse(rsActive, 'The document loads a part from another computer.');
    Start := Pos('<', Low, Stop);
  end;
end;

type
  TEntry = class
    Name: string;
    Method, Crc: LongWord;
    Packed_, Size, Head, Start: Int64;
  end;

function CompareEntries(A, B: Pointer): Integer;
begin
  Result := 0;
  if TEntry(A).Head < TEntry(B).Head then Result := -1
  else if TEntry(A).Head > TEntry(B).Head then Result := 1;
end;

procedure TChecker.CheckZip;
var
  Entries: TList;
  Names: TStringList;
  EndAt, At, Stop: Int64;
  Count, I, Used: Integer;
  Total: Int64;
  Item: TEntry;
  Low, Kind: string;
  IsOffice, HasMacros: Boolean;

  procedure CheckEntryName(const Name: string; Mode: LongWord);
  var
    Path: string;
    J: Integer;
  begin
    Path := '/' + StringReplace(Name, '\', '/', [rfReplaceAll]) + '/';
    if (Name = '') or (Name[1] in ['/', '\']) or (Pos('/../', Path) > 0) or (Pos('/./', Path) > 0) or
      (Length(Name) > 1024) or (Length(Name) > 1) and (Name[2] = ':') then
      Refuse(rsBadName, 'A name in the archive leads out of its folder.');
    for J := 1 to Length(Name) do
      if Name[J] in [#0..#31, #127] then
        Refuse(rsBadName, 'A name in the archive has characters that nobody can see.');
    if Mode and $F000 = $A000 then
      Refuse(rsBadName, 'There is a link in the archive.');
  end;

  function Has(const Name: string): Boolean;
  begin
    Result := Names.IndexOf(Name) >= 0;
  end;

begin
  IsA('application/zip', 'zip');
  { The end, and behind it a text of up to 64 KB }
  EndAt := FSize - 21;
  while (EndAt >= 1) and (EndAt >= FSize - 21 - 65535) and
    not (Starts('PK'#5#6, EndAt) and (EndAt + 21 + U16(EndAt + 20) = FSize)) do
    Dec(EndAt);
  if (EndAt < 1) or not Starts('PK'#5#6, EndAt) then
    Refuse(rsBroken, 'The archive has no end.');
  Count := U16(EndAt + 10);
  if (U16(EndAt + 4) <> 0) or (U16(EndAt + 6) <> 0) or (Integer(U16(EndAt + 8)) <> Count) then
    Refuse(rsUnsupported, 'The archive has several parts.');
  if (Count = $FFFF) or (U32(EndAt + 16) = $FFFFFFFF) then
    Refuse(rsUnsupported, 'The archive is of the kind for more than 4 GB.');
  if Count > MaxEntries then
    Refuse(rsTooLarge, Format('The archive has %d files.', [Count]));
  Stop := Int64(U32(EndAt + 16)) + 1;
  { Programs take one end or the other, if there is something between. }
  if Stop + U32(EndAt + 12) <> EndAt then
    Refuse(rsBroken, 'The parts of the archive do not fit together.');
  Entries := TList.Create;
  Names := TStringList.Create;
  try
    Names.CaseSensitive := False;
    Names.UseLocale := False;
    Names.Sorted := True;
    At := Stop;
    Total := 0;
    for I := 1 to Count do
    begin
      if not Starts('PK'#1#2, At) then
        Refuse(rsBroken, 'The list of the archive is wrong.');
      Item := TEntry.Create;
      Entries.Add(Item);
      if U16(At + 8) and $2041 <> 0 then
        Refuse(rsEncrypted, 'The archive is encrypted.');
      Item.Method := U16(At + 10);
      Item.Crc := U32(At + 16);
      Item.Packed_ := U32(At + 20);
      Item.Size := U32(At + 24);
      Item.Head := Int64(U32(At + 42)) + 1;
      Need(At + 46, U16(At + 28));
      Item.Name := Copy(FData, At + 46, U16(At + 28));
      if not (Item.Method in [0, 8]) then
        Refuse(rsUnsupported, 'The archive is packed in an unusual way.');
      CheckEntryName(Item.Name, U32(At + 38) shr 16);
      if Has(Item.Name) then
        Refuse(rsBadName, 'A name is in the archive twice.');
      Names.Add(Item.Name);
      Inc(Total, Item.Size);
      if Total > MaxUnpacked then
        Refuse(rsTooLarge, Format('The file unpacks to more than %d MB.', [MaxUnpacked div (1024 * 1024)]));
      Inc(At, 46 + U16(At + 28) + U16(At + 30) + U16(At + 32));
    end;
    if At <> EndAt then
      Refuse(rsBroken, 'The list of the archive is wrong.');
    FReport.Add('entries', Count);
    FReport.Add('unpacked', Total);

    IsOffice := Has('[Content_Types].xml');
    if Has('xl/workbook.xml') and IsOffice then
      IsA('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'xlsx')
    else if Has('word/document.xml') and IsOffice then
      IsA('application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'docx')
    else if Has('ppt/presentation.xml') and IsOffice then
      IsA('application/vnd.openxmlformats-officedocument.presentationml.presentation', 'pptx')
    else if IsOffice then
      Refuse(rsUnsupported, 'This kind of document is not known.')
    else if Has('mimetype') and Has('Contents/content.hpf') then
    begin
      IsA('application/hwp+zip', 'hwpx');
      IsOffice := True;
    end;
    HasMacros := False;
    if IsOffice then
      for I := 0 to Names.Count - 1 do
      begin
        Low := LowerCase(Names[I]);
        HasMacros := HasMacros or (ExtractFileName(Low) = 'vbaproject.bin') or
          (Pos('/macrosheets/', Low) > 0) or (Pos('/activex/', Low) > 0) or
          (Pos('scripts/', Low) = 1) and (FReport.Strings['extension'] = 'hwpx') and
          (ExtractFileExt(Low) = '.js');
      end;

    Entries.Sort(@CompareEntries);
    At := 1;
    for I := 0 to Entries.Count - 1 do
    begin
      Item := TEntry(Entries[I]);
      { Files that share their bytes make a small archive endless. }
      if (Item.Head < At) or not Starts('PK'#3#4, Item.Head) then
        Refuse(rsBroken, 'The files of the archive do not fit together.');
      if (Copy(FData, Item.Head + 30, U16(Item.Head + 26)) <> Item.Name) or
        (U16(Item.Head + 8) <> Item.Method) then
        Refuse(rsBroken, 'The archive says two things about a file.');
      Item.Start := Item.Head + 30 + U16(Item.Head + 26) + U16(Item.Head + 28);
      At := Item.Start + Item.Packed_;
      if At > Stop then
        Refuse(rsBroken, 'The files of the archive do not fit together.');
      Low := LowerCase(ExtractFileExt(Item.Name));
      FCount := 0;
      FCrc := crc32(0, nil, 0);
      FText := '';
      FKeepText := IsOffice and ((Low = '.rels') or (Item.Name = 'mimetype'));
      FLooksForDoctype := IsOffice and ((Low = '.rels') or (Low = '.xml') or (Low = '.vml') or (Low = '.hpf'));
      if Item.Method = 0 then
      begin
        if Item.Packed_ > 0 then
          TakePart(@FData[Item.Start], Item.Packed_);
        Used := Item.Packed_;
      end
      else if not Unpack(Item.Start, Item.Packed_, True, @TakePart, Used) then
        Refuse(rsBroken, 'A file of the archive cannot be unpacked.');
      if (FCount <> Item.Size) or (FCrc <> Item.Crc) or (Used <> Item.Packed_) then
        Refuse(rsBroken, 'A file of the archive is not what its list says.');
      if Low = '.rels' then
        CheckRelations(FText);
      if (Item.Name = 'mimetype') and IsOffice then
      begin
        Kind := FText;
        if Trim(Kind) <> 'application/hwp+zip' then
          Refuse(rsBroken, 'The document does not say what it is.');
      end;
      Told(At);
    end;
    if HasMacros then
      Refuse(rsActive, 'The document has macros.');
  finally
    for I := 0 to Entries.Count - 1 do
      TEntry(Entries[I]).Free;
    Entries.Free;
    Names.Free;
  end;
end;

{ Text }

{ UTF-8, or what Excel writes in Korean }
function TChecker.CheckText: Boolean;
var
  Kind: string;
  I, More: Integer;
  IsUtf8, IsKorean: Boolean;
  Code: LongWord;
begin
  Kind := LowerCase(Copy(ExtractFileExt(FName), 2, MaxInt));
  case Kind of
    'txt', 'log', 'md': ;
    'csv', 'tsv', 'json': ;
  else
    Exit(False);
  end;
  IsUtf8 := True;
  I := 1;
  while I <= FSize do
  begin
    if I and $FFFF = 0 then Told(I);
    case FData[I] of
      #0..#8, #11, #14..#26, #28..#31, #127: Exit(False);
      #$C2..#$DF: More := 1;
      #$E0..#$EF: More := 2;
      #$F0..#$F4: More := 3;
      #$80..#$C1, #$F5..#$FF:
        begin
          IsUtf8 := False;
          Break;
        end;
    else
      Inc(I);
      Continue;
    end;
    Code := Ord(FData[I]) and ($3F shr More);
    if I + More > FSize then
    begin
      IsUtf8 := False;
      Break;
    end;
    while More > 0 do
    begin
      Inc(I);
      if not (FData[I] in [#$80..#$BF]) then
      begin
        IsUtf8 := False;
        Break;
      end;
      Code := Code shl 6 or Ord(FData[I]) and $3F;
      Dec(More);
    end;
    if not IsUtf8 or (Code < $80) or (Code >= $D800) and (Code < $E000) or (Code > $10FFFF) then
    begin
      IsUtf8 := False;
      Break;
    end;
    Inc(I);
  end;
  if not IsUtf8 then
  begin
    IsKorean := True;
    I := 1;
    while IsKorean and (I <= FSize) do
    begin
      if I and $FFFF = 0 then Told(I);
      case FData[I] of
        #0..#8, #11, #14..#26, #28..#31, #127, #$80, #$FF: IsKorean := False;
        #$81..#$FE:
          begin
            IsKorean := (I < FSize) and (FData[I + 1] in ['A'..'Z', 'a'..'z', #$81..#$FE]);
            Inc(I);
          end;
      end;
      Inc(I);
    end;
    if not IsKorean then Exit(False);
  end;
  case Kind of
    'csv': IsA('text/csv', Kind);
    'tsv': IsA('text/tab-separated-values', Kind);
    'json': IsA('application/json', Kind);
  else
    IsA('text/plain', Kind);
  end;
  if IsUtf8 then
    FReport.Add('charset', 'utf-8')
  else
    FReport.Add('charset', 'cp949');
  Result := True;
end;

function TChecker.Run: string;
begin
  try
    if FSize = 0 then
      Refuse(rsEmpty, 'The file is empty.');
    if Starts(#$89'PNG'#13#10#$1A#10) then CheckPng
    else if Starts(#$FF#$D8#$FF) then CheckJpeg
    else if Starts('GIF87a') or Starts('GIF89a') then CheckGif
    else if Starts('RIFF') and Starts('WEBP', 9) then CheckWebp
    else if Starts('%PDF-') then CheckPdf
    else if Starts('PK'#3#4) then CheckZip
    else if Starts('BM') and (FSize > 54) and (FData[7] = #0) and (FData[8] = #0) then CheckBmp
    else if not CheckText then
      Refuse(rsUnsupported, 'This type of file is not known.');
    FReport.Booleans['ok'] := True;
    if FProgress <> nil then
      FProgress(100);
  except
    on E: ERefused do
    begin
      FReport.Booleans['ok'] := False;
      FReport.Strings['reason'] := E.Reason;
      FReport.Strings['detail'] := E.Message;
    end;
  end;
  Result := FReport.AsJSON;
end;

function CheckUpload(const Name: string; const Data: RawByteString; Progress: TCheckProgress): string;
var
  Checker: TChecker;
begin
  Checker := TChecker.Create(Name, Data, Progress);
  try
    Result := Checker.Run;
  finally
    Checker.Free;
  end;
end;

end.
