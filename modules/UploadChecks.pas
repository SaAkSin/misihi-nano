{ Looks at a file that somebody has uploaded: what it really is, whether it is whole, and
  whether it has something in it that such a file should not have.

  It is meant to run in the module Upload, because whoever has made the file may have made it
  to break programs that read it. Nothing here needs the module, so the tests call it directly.

  This is no virus scanner. A file that passes has the form that it says, and none of the parts
  that are listed at the constants rs... below. Of the types that are only allowed on request,
  such as films, it knows little more than that they are what they say.

  The file can be larger than the memory. Only a part of it is there at a time. }
unit UploadChecks;

{$mode objfpc}{$H+}
{ The file may have been made to break this program. A wrong index or a number that does not fit
  is an exception then, and not a look into other memory. Pointers have no such checks: what they
  read is bounded by Look and Unpack, and what they write goes through Put. }
{$R+}{$Q+}

interface

uses
  SysUtils;

const
  { Why a file is refused }
  rsEmpty = 'empty';
  { It is of a type that the settings do not allow. }
  rsNotAllowed = 'not_allowed';
  { The settings are wrong, and not the file. }
  rsSettings = 'settings';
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
  { What an archive may grow to, or ten times its size if that is more }
  MaxUnpacked = 256 * 1024 * 1024;
  MaxEntries = 10000;

type
  { Takes a part of the file. Offset begins with 0. }
  TReadPart = procedure(Offset: Int64; out Buffer; Count: Integer) of object;
  TCheckProgress = procedure(Percent: Integer);

(* The answer is JSON:

    {"ok": true, "type": "image/png", "extension": "png", "width": 800, "height": 600}
    {"ok": false, "reason": "broken", "detail": "The picture ends too early.", "type": "image/png"}

  Name is what the visitor calls the file. It only says which kind of text a text is. *)
function CheckUpload(const Name: string; const Data: RawByteString;
  Progress: TCheckProgress = nil): string;
(* The same for a file that is somewhere else. Settings are JSON, and all of them can be missing:

    {"name": "a.png", "allow": "default,svg", "block": "zip", "pixels": 100}

  allow and block have the extensions and groups of the table Types below, default, or * for
  all, also for those that nobody knows. block wins. pixels are millions. *)
function CheckFile(const Settings: string; Size: Int64; Read: TReadPart;
  Progress: TCheckProgress = nil): string;

implementation

uses
  Classes, Math, fpjson, jsonparser, paszlib;

type
  TFileType = record
    Extension, Kind, Groups: string;
  end;

const
  Types: array[0..52] of TFileType = (
    (Extension: 'png'; Kind: 'image/png'; Groups: 'default images'),
    (Extension: 'jpg'; Kind: 'image/jpeg'; Groups: 'default images'),
    (Extension: 'gif'; Kind: 'image/gif'; Groups: 'default images'),
    (Extension: 'bmp'; Kind: 'image/bmp'; Groups: 'default images'),
    (Extension: 'webp'; Kind: 'image/webp'; Groups: 'default images'),
    (Extension: 'heic'; Kind: 'image/heic'; Groups: 'images'),
    (Extension: 'avif'; Kind: 'image/avif'; Groups: 'images'),
    (Extension: 'tiff'; Kind: 'image/tiff'; Groups: 'images'),
    (Extension: 'ico'; Kind: 'image/vnd.microsoft.icon'; Groups: 'images'),
    (Extension: 'svg'; Kind: 'image/svg+xml'; Groups: ''),
    (Extension: 'pdf'; Kind: 'application/pdf'; Groups: 'default documents'),
    (Extension: 'xlsx'; Kind: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'; Groups: 'default documents'),
    (Extension: 'docx'; Kind: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'; Groups: 'default documents'),
    (Extension: 'pptx'; Kind: 'application/vnd.openxmlformats-officedocument.presentationml.presentation'; Groups: 'default documents'),
    (Extension: 'hwpx'; Kind: 'application/hwp+zip'; Groups: 'default documents'),
    (Extension: 'hwp'; Kind: 'application/x-hwp'; Groups: 'documents'),
    (Extension: 'doc'; Kind: 'application/msword'; Groups: 'documents'),
    (Extension: 'xls'; Kind: 'application/vnd.ms-excel'; Groups: 'documents'),
    (Extension: 'ppt'; Kind: 'application/vnd.ms-powerpoint'; Groups: 'documents'),
    (Extension: 'odt'; Kind: 'application/vnd.oasis.opendocument.text'; Groups: 'documents'),
    (Extension: 'ods'; Kind: 'application/vnd.oasis.opendocument.spreadsheet'; Groups: 'documents'),
    (Extension: 'odp'; Kind: 'application/vnd.oasis.opendocument.presentation'; Groups: 'documents'),
    (Extension: 'epub'; Kind: 'application/epub+zip'; Groups: 'documents'),
    (Extension: 'xlsm'; Kind: 'application/vnd.ms-excel.sheet.macroEnabled.12'; Groups: 'macros'),
    (Extension: 'docm'; Kind: 'application/vnd.ms-word.document.macroEnabled.12'; Groups: 'macros'),
    (Extension: 'pptm'; Kind: 'application/vnd.ms-powerpoint.presentation.macroEnabled.12'; Groups: 'macros'),
    (Extension: 'txt'; Kind: 'text/plain'; Groups: 'default text'),
    (Extension: 'log'; Kind: 'text/plain'; Groups: 'default text'),
    (Extension: 'md'; Kind: 'text/plain'; Groups: 'default text'),
    (Extension: 'csv'; Kind: 'text/csv'; Groups: 'default text'),
    (Extension: 'tsv'; Kind: 'text/tab-separated-values'; Groups: 'default text'),
    (Extension: 'json'; Kind: 'application/json'; Groups: 'default text'),
    (Extension: 'zip'; Kind: 'application/zip'; Groups: 'default archives'),
    (Extension: '7z'; Kind: 'application/x-7z-compressed'; Groups: 'archives'),
    (Extension: 'rar'; Kind: 'application/vnd.rar'; Groups: 'archives'),
    (Extension: 'gz'; Kind: 'application/gzip'; Groups: 'archives'),
    (Extension: 'tar'; Kind: 'application/x-tar'; Groups: 'archives'),
    (Extension: 'mp3'; Kind: 'audio/mpeg'; Groups: 'audio'),
    (Extension: 'm4a'; Kind: 'audio/mp4'; Groups: 'audio'),
    (Extension: 'wav'; Kind: 'audio/wav'; Groups: 'audio'),
    (Extension: 'ogg'; Kind: 'audio/ogg'; Groups: 'audio'),
    (Extension: 'flac'; Kind: 'audio/flac'; Groups: 'audio'),
    (Extension: 'mp4'; Kind: 'video/mp4'; Groups: 'video'),
    (Extension: 'mov'; Kind: 'video/quicktime'; Groups: 'video'),
    (Extension: 'webm'; Kind: 'video/webm'; Groups: 'video'),
    (Extension: 'mkv'; Kind: 'video/x-matroska'; Groups: 'video'),
    (Extension: 'avi'; Kind: 'video/x-msvideo'; Groups: 'video'),
    (Extension: 'exe'; Kind: 'application/vnd.microsoft.portable-executable'; Groups: 'programs'),
    (Extension: 'elf'; Kind: 'application/x-elf'; Groups: 'programs'),
    (Extension: 'macho'; Kind: 'application/x-mach-binary'; Groups: 'programs'),
    (Extension: 'wasm'; Kind: 'application/wasm'; Groups: 'programs'),
    (Extension: 'class'; Kind: 'application/java-vm'; Groups: 'programs'),
    (Extension: 'bin'; Kind: 'application/octet-stream'; Groups: '')
  );

  WindowSize = 1024 * 1024;

type
  ERefused = class(Exception)
    Reason: string;
    constructor Create(const AReason, Detail: string);
  end;

  TSink = procedure(P: PByte; Count: Integer) of object;

  TChecker = class
  private
    FName: string;
    FSize: Int64;
    FRead: TReadPart;
    { The part that is here. FFrom is the place of its first byte, as in FData. }
    FRoom: RawByteString;
    FFrom, FHave: Int64;
    { What the settings say }
    FAllow, FBlock: string;
    FMaxPixels, FMaxUnpacked: Int64;
    FMaxEntries: Integer;
    { The parts of a stream that lies in several ones }
    FPieces: array of record At, Size: Int64; end;
    FPieceCount: Integer;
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
    function GetByte(At: Int64): AnsiChar; inline;
    procedure Load(At: Int64);
    { Points to what is here from At on, and says how much that is, up to Count }
    function Look(At, Count: Int64; out P: PByte): Integer;
    { Up to Count bytes }
    function Part(At, Count: Int64): RawByteString;
    function CrcOf(At, Count: Int64): LongWord;
    procedure Told(At: Int64);
    procedure Need(At, Count: Int64);
    function U16(At: Int64): LongWord;
    function U32(At: Int64): LongWord;
    function U64(At: Int64): Int64;
    function Big16(At: Int64): LongWord;
    function Big32(At: Int64): LongWord;
    function Starts(const Text: RawByteString; At: Int64 = 1): Boolean;
    function Allows(const Extension: string): Boolean;
    { What the file is. MayStay: whether it can turn out to be something else }
    procedure IsA(const Extension: string; MayStay: Boolean = False);
    { For a file that looks like nothing known }
    procedure IsUnknown(const Detail: string);
    procedure Picture(Width, Height: Int64);
    { At is the first byte behind the end of the file as its format says. }
    procedure CheckRest(At: Int64);
    { With a Count of 0 it takes FPieces. }
    function Unpack(At, Count: Int64; IsRaw: Boolean; Sink: TSink; out Used: Int64): Boolean;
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
    procedure CheckOle;
    procedure CheckBoxes;
    procedure CheckRiff(const Extension: string);
    function IsSvg: Boolean;
    procedure CheckSvg;
    function CheckText: Boolean;
    function CheckOthers: Boolean;
    property FData[At: Int64]: AnsiChar read GetByte;
  public
    constructor Create(Size: Int64; Read: TReadPart; Progress: TCheckProgress);
    destructor Destroy; override;
    procedure TakeSettings(const Text: string);
    function Run(const Settings: string): string;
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

{ Lists of words with commas or spaces between }
function HasWord(const List, Word: string): Boolean;
begin
  Result := Pos(' ' + Word + ' ', ' ' + StringReplace(List, ',', ' ', [rfReplaceAll]) + ' ') > 0;
end;

{ Copies into a text, but never behind its end }
procedure Put(P: PByte; Count: Integer; var Text: RawByteString; At: Int64);
begin
  if (Count < 0) or (At < 1) or (At + Count - 1 > Length(Text)) then
    raise ERangeError.Create('The room for the copy is too small.');
  if Count > 0 then
    Move(P^, Text[At], Count);
end;

constructor TChecker.Create(Size: Int64; Read: TReadPart; Progress: TCheckProgress);
begin
  inherited Create;
  FSize := Size;
  FRead := Read;
  FProgress := Progress;
  FReport := TJSONObject.Create;
  FAllow := 'default';
  FMaxPixels := MaxPixels;
  FMaxUnpacked := Max(Int64(MaxUnpacked), FSize * 10);
  FMaxEntries := EnsureRange(FSize div 10000, MaxEntries, MaxEntries * 10);
end;

procedure TChecker.TakeSettings(const Text: string);
var
  Data: TJSONData;
  Item: TJSONEnum;
  Word: string;
  Found: Boolean;
  I: Integer;
begin
  Data := nil;
  try
    try
      Data := GetJSON(Text);
    except
      Refuse(rsSettings, 'The settings are no JSON.');
    end;
    if not (Data is TJSONObject) then
      Refuse(rsSettings, 'The settings are no object.');
    for Item in Data do
      if (Item.Key = 'pixels') and (Item.Value.JSONType = jtNumber) and (Item.Value.AsInt64 > 0) and
        (Item.Value.AsInt64 < 1000 * 1000) then
        FMaxPixels := Item.Value.AsInt64 * 1000 * 1000
      else if (Item.Key = 'name') and (Item.Value.JSONType = jtString) then
        FName := Item.Value.AsString
      else if (Item.Key = 'allow') and (Item.Value.JSONType = jtString) then
        FAllow := LowerCase(Item.Value.AsString)
      else if (Item.Key = 'block') and (Item.Value.JSONType = jtString) then
        FBlock := LowerCase(Item.Value.AsString)
      else
        Refuse(rsSettings, 'The setting ' + Item.Key + ' is unknown or wrong.');
  finally
    Data.Free;
  end;
  { A type that is written wrong must not go unnoticed. }
  for Word in (FAllow + ',' + FBlock).Split([',', ' ']) do
  begin
    Found := (Word = '') or (Word = '*');
    for I := 0 to High(Types) do
      Found := Found or (Types[I].Extension = Word) or HasWord(Types[I].Groups, Word);
    if not Found then
      Refuse(rsSettings, 'There is no type of file with the name ' + Word + '.');
  end;
end;

destructor TChecker.Destroy;
begin
  FReport.Free;
  inherited Destroy;
end;

procedure TChecker.Load(At: Int64);
var
  Count: Integer;
begin
  if (At < 1) or (At > FSize) then
    Refuse(rsBroken, 'The file ends too early.');
  { A little before it, or most of it before when the way goes back }
  if (At < FFrom) and (At > FFrom - WindowSize) then
    FFrom := At - WindowSize + 4096
  else
    FFrom := At - 256;
  if FFrom < 1 then
    FFrom := 1;
  Count := Min(WindowSize, FSize - FFrom + 1);
  if Length(FRoom) < Count then
    SetLength(FRoom, Count);
  FHave := 0;
  FRead(FFrom - 1, FRoom[1], Count);
  FHave := Count;
end;

function TChecker.GetByte(At: Int64): AnsiChar;
begin
  if (At < FFrom) or (At >= FFrom + FHave) then
    Load(At);
  Result := FRoom[At - FFrom + 1];
end;

function TChecker.Look(At, Count: Int64; out P: PByte): Integer;
begin
  if (At < FFrom) or (At >= FFrom + FHave) then
    Load(At);
  P := @FRoom[At - FFrom + 1];
  Result := Min(Count, FFrom + FHave - At);
  if Result < 0 then
    raise ERangeError.Create('The part of the file has a wrong size.');
end;

function TChecker.Part(At, Count: Int64): RawByteString;
var
  P: PByte;
  Made, N: Integer;
begin
  Count := Min(Count, FSize - At + 1);
  if Count < 1 then Exit('');
  SetLength(Result, Count);
  Made := 0;
  while Made < Count do
  begin
    N := Look(At + Made, Count - Made, P);
    Put(P, N, Result, Made + 1);
    Inc(Made, N);
  end;
end;

function TChecker.CrcOf(At, Count: Int64): LongWord;
var
  P: PByte;
  N: Integer;
begin
  Result := crc32(0, nil, 0);
  while Count > 0 do
  begin
    N := Look(At, Count, P);
    Result := crc32(Result, PAnsiChar(P), N);
    Inc(At, N);
    Dec(Count, N);
  end;
end;

procedure TChecker.Told(At: Int64);
begin
  if FProgress <> nil then
    FProgress(At * 100 div FSize);
end;

procedure TChecker.Need(At, Count: Int64);
begin
  if (At < 1) or (Count < 0) or (At > FSize) and (Count > 0) or (Count > FSize - At + 1) then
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

{ Refuses what no file can have }
function TChecker.U64(At: Int64): Int64;
begin
  Result := U32(At) or Int64(U32(At + 4)) shl 32;
  if (Result < 0) or (Result > Int64(1) shl 60) then
    Refuse(rsBroken, 'A size in the file is wrong.');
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
var
  I: Integer;
begin
  Result := (At >= 1) and (At + Length(Text) - 1 <= FSize);
  for I := 1 to Length(Text) do
    if not Result or (FData[At + I - 1] <> Text[I]) then
      Exit(False);
end;

function TChecker.Allows(const Extension: string): Boolean;
var
  Groups: string;
  I: Integer;

  function IsIn(const List: string): Boolean;
  var
    Group: string;
  begin
    Result := HasWord(List, '*') or HasWord(List, Extension);
    for Group in Groups.Split([' ']) do
      Result := Result or (Group <> '') and HasWord(List, Group);
  end;

begin
  Groups := '';
  for I := 0 to High(Types) do
    if Types[I].Extension = Extension then
      Groups := Types[I].Groups;
  Result := IsIn(FAllow) and not IsIn(FBlock);
end;

procedure TChecker.IsA(const Extension: string; MayStay: Boolean);
var
  I: Integer;
begin
  for I := 0 to High(Types) do
    if Types[I].Extension = Extension then
      FReport.Strings['type'] := Types[I].Kind;
  FReport.Strings['extension'] := Extension;
  if not MayStay and not Allows(Extension) then
    Refuse(rsNotAllowed, 'The settings do not allow ' + Extension + '.');
end;

procedure TChecker.IsUnknown(const Detail: string);
begin
  if not Allows('bin') then
    Refuse(rsUnsupported, Detail);
  IsA('bin');
end;

procedure TChecker.Picture(Width, Height: Int64);
begin
  if (Width < 1) or (Height < 1) then
    Refuse(rsBroken, 'The picture has no size.');
  FReport.Add('width', Width);
  FReport.Add('height', Height);
  { Their product may be too large for a number. }
  if Width > FMaxPixels div Height then
    Refuse(rsTooLarge, Format('The picture has %d x %d pixels.', [Width, Height]));
end;

{ Phones put things of their own behind a picture, so not everything there is wrong. But it may
  not be a file that another program would take this one for. }
procedure TChecker.CheckRest(At: Int64);
var
  I: Int64;
  Low: string;
begin
  I := At - 1;
  while I < FSize do
  begin
    Inc(I);
    case FData[I] of
      'P': if Starts('PK'#5#6, I) or Starts('PK'#1#2, I) then
          Refuse(rsHidden, 'There is an archive behind the end of the file.');
      '%': if Starts('%PDF-', I) then
          Refuse(rsHidden, 'There is a PDF behind the end of the file.');
      '<':
        begin
          Low := LowerCase(Part(I, 9));
          if (Copy(Low, 1, 5) = '<?php') or (Copy(Low, 1, 7) = '<script') or
            (Copy(Low, 1, 5) = '<html') or (Low = '<!doctype') then
            Refuse(rsHidden, 'There is a script behind the end of the file.');
        end;
    end;
  end;
end;

{ Returns False when there is something wrong with the packed bytes. Raises ERefused for too many
  bytes. IsRaw: as in a zip file, without the head of zlib }
function TChecker.Unpack(At, Count: Int64; IsRaw: Boolean; Sink: TSink; out Used: Int64): Boolean;
var
  Stream: TZStream;
  Room: array of Byte;
  P: PByte;
  Bits, Code, Made, Piece: Integer;
  IsInPieces: Boolean;
begin
  Used := 0;
  Piece := 0;
  IsInPieces := Count = 0;
  if not IsInPieces then
    Need(At, Count);
  FillChar(Stream, SizeOf(Stream), 0);
  Bits := 15;
  if IsRaw then Bits := -15;
  if inflateInit2(Stream, Bits) <> Z_OK then
    raise EOutOfMemory.Create('There is no memory to unpack the file.');
  try
    SetLength(Room, 65536);
    repeat
      if Stream.avail_in = 0 then
      begin
        if IsInPieces and (Count = 0) and (Piece < FPieceCount) then
        begin
          At := FPieces[Piece].At;
          Count := FPieces[Piece].Size;
          Inc(Piece);
        end;
        if Count > 0 then
        begin
          Stream.avail_in := Look(At, Count, P);
          Stream.next_in := Pointer(P);
          Inc(At, Stream.avail_in);
          Dec(Count, Stream.avail_in);
          Inc(Used, Stream.avail_in);
        end;
      end;
      Stream.next_out := @Room[0];
      Stream.avail_out := Length(Room);
      Code := inflate(Stream, Z_NO_FLUSH);
      Made := Length(Room) - Integer(Stream.avail_out);
      Inc(FUnpacked, Made);
      if FUnpacked > FMaxUnpacked then
        Refuse(rsTooLarge, Format('The file unpacks to more than %d MB.', [FMaxUnpacked div (1024 * 1024)]));
      if Made > 0 then
        Sink(@Room[0], Made);
      Told(At - Integer(Stream.avail_in) - 1);
    until (Code <> Z_OK) or (Made = 0) and (Stream.avail_in = 0) and (Count = 0) and
      (not IsInPieces or (Piece = FPieceCount));
    Result := Code = Z_STREAM_END;
    Dec(Used, Stream.avail_in);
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
  At, Size, Used: Int64;
  Kind: RawByteString;
  Width, Height, Wanted: Int64;
  Depth, Colour, I: Integer;
  Interlaced: Boolean;

  function Bytes(W, H: Int64): Int64;
  begin
    Result := 0;
    if (W > 0) and (H > 0) then
      Result := H * (1 + (W * Channels[Colour] * Depth + 7) div 8);
  end;

begin
  IsA('png');
  At := 9;
  Width := 0;
  FPieceCount := 0;
  repeat
    Size := Big32(At);
    Need(At, Size + 12);
    Kind := Part(At + 4, 4);
    if CrcOf(At + 4, Size + 4) <> Big32(At + 8 + Size) then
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
    else if (Kind = 'IDAT') and (Size > 0) then
    begin
      if FPieceCount = Length(FPieces) then
      begin
        if FPieceCount > 1024 * 1024 then
          Refuse(rsTooLarge, 'The picture has too many parts.');
        SetLength(FPieces, FPieceCount * 2 + 16);
      end;
      FPieces[FPieceCount].At := At + 8;
      FPieces[FPieceCount].Size := Size;
      Inc(FPieceCount);
    end;
    Inc(At, Size + 12);
  until Kind = 'IEND';
  Wanted := 0;
  if Interlaced then
    for I := 1 to 7 do
      Inc(Wanted, Bytes((Width - FirstX[I] + StepX[I] - 1) div StepX[I],
        (Height - FirstY[I] + StepY[I] - 1) div StepY[I]))
  else
    Wanted := Bytes(Width, Height);
  { The limit is that of the pixels, which has been looked at. }
  FMaxUnpacked := Max(FMaxUnpacked, Wanted + 65536);
  FCount := 0;
  { The picture is one stream in several parts. }
  if (FPieceCount = 0) or not Unpack(0, 0, False, @CountBytes, Used) or (FCount <> Wanted) then
    Refuse(rsBroken, 'The pixels of the picture cannot be read.');
  CheckRest(At);
end;

{ JPEG. It looks at the parts, and does not compute the pixels. }

procedure TChecker.CheckJpeg;
var
  At, I: Int64;
  Size, Total: Integer;
  Mark: Byte;
  HasFrame, HasScan: Boolean;
begin
  IsA('jpg');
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
  At: Int64;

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
  IsA('gif');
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
  IsA('bmp');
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
  IsA('webp');
  Stop := 9 + Int64(U32(5));
  Need(1, Stop - 1);
  At := 13;
  HasPicture := False;
  HasSize := False;
  while At < Stop do
  begin
    Kind := Part(At, 4);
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
          if Part(At + 11, 3) <> #$9D#$01#$2A then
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
    Put(@FText[1], Length(FText), Text, 1);
  Put(P, Count, Text, Length(FText) + 1);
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
  I, At, Used, Last: Int64;
  J: Integer;
  Name: string;
  Text: RawByteString;
  HasStart: Boolean;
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
  IsA('pdf');
  HasStart := False;
  HasObjects := False;
  WasRead := False;
  Last := 0;
  I := 0;
  while I < FSize do
  begin
    Inc(I);
    if I and $FFFF = 0 then Told(I);
    case FData[I] of
      '/':
        begin
          Text := Part(I, 100);
          Name := PdfName(@Text[1], PAnsiChar(@Text[1]) + Length(Text));
          CheckName(Name);
          if Name = 'ObjStm' then
            HasObjects := True;
        end;
      's':
        if Starts('startxref', I) then
          HasStart := True
        else if HasObjects and Starts('stream', I) and ((I < 4) or not Starts('end', I - 3)) then
        begin
          At := I + 6;
          if Starts(#13#10, At) then Inc(At, 2)
          else if Starts(#10, At) or Starts(#13, At) then Inc(At);
          FText := '';
          if (At <= FSize) and Unpack(At, FSize - At + 1, False, @TakeNames, Used) then
          begin
            WasRead := True;
            { The rest, with an end behind the last name }
            FText := FText + StringOfChar(' ', 128);
            for J := 1 to Length(FText) - 128 do
              if FText[J] = '/' then
                CheckName(PdfName(@FText[J], PAnsiChar(@FText[1]) + Length(FText)));
          end;
        end;
      'e': if Starts('endobj', I) then EndObject;
      '%': if Starts('%%EOF', I) then Last := I;
    end;
  end;
  EndObject;
  if (Last = 0) or (Last < FSize - 2048) or not HasStart then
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
    Put(P, Count, FText, I + 1);
  end;
  if not FLooksForDoctype then Exit;
  { Without the zeros, UTF-16 looks like ASCII. FText has the last bytes of the part before. }
  Start := 0;
  if not FKeepText then
    Start := Length(FText);
  SetLength(Text, Start + Count);
  if Start > 0 then
    Put(@FText[1], Start, Text, 1);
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
  EndAt, ListEnd, At, Stop, Extra, ExtraEnd, Used, Total: Int64;
  Count, I, Taken: Integer;
  P: PByte;
  Item: TEntry;
  Low, Kind, Macros: string;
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
  IsA('zip', True);
  { The end, and behind it a text of up to 64 KB }
  EndAt := FSize - 21;
  while (EndAt >= 1) and (EndAt >= FSize - 21 - 65535) and
    not (Starts('PK'#5#6, EndAt) and (EndAt + 21 + U16(EndAt + 20) = FSize)) do
    Dec(EndAt);
  if (EndAt < 1) or not Starts('PK'#5#6, EndAt) then
    Refuse(rsBroken, 'The archive has no end.');
  ListEnd := EndAt;
  if Starts('PK'#6#7, EndAt - 20) then
  begin
    { For more than 4 GB or 65535 files there is another end before this one. }
    ListEnd := U64(EndAt - 12) + 1;
    if not Starts('PK'#6#6, ListEnd) or (ListEnd + 12 + U64(ListEnd + 4) <> EndAt - 20) then
      Refuse(rsBroken, 'The archive has no end.');
    if (U32(ListEnd + 16) <> 0) or (U32(ListEnd + 20) <> 0) or (U64(ListEnd + 24) <> U64(ListEnd + 32)) then
      Refuse(rsUnsupported, 'The archive has several parts.');
    Total := U64(ListEnd + 32);
    Stop := U64(ListEnd + 48) + 1;
    Used := U64(ListEnd + 40);
    { Programs take one or the other. }
    if (U16(EndAt + 10) <> $FFFF) and (U16(EndAt + 10) <> Total) or
      (U32(EndAt + 12) <> $FFFFFFFF) and (U32(EndAt + 12) <> Used) or
      (U32(EndAt + 16) <> $FFFFFFFF) and (Int64(U32(EndAt + 16)) + 1 <> Stop) then
      Refuse(rsBroken, 'The archive has two ends that do not fit together.');
  end
  else
  begin
    Total := U16(EndAt + 10);
    if (U16(EndAt + 4) <> 0) or (U16(EndAt + 6) <> 0) or (U16(EndAt + 8) <> Total) then
      Refuse(rsUnsupported, 'The archive has several parts.');
    Stop := Int64(U32(EndAt + 16)) + 1;
    Used := U32(EndAt + 12);
  end;
  if Total > FMaxEntries then
    Refuse(rsTooLarge, Format('The archive has %d files.', [Total]));
  if Used > 64 * 1024 * 1024 then
    Refuse(rsTooLarge, 'The list of the archive is too large.');
  Count := Total;
  { Programs take one end or the other, if there is something between. }
  if Stop + Used <> ListEnd then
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
      Item.Name := Part(At + 46, U16(At + 28));
      Extra := At + 46 + U16(At + 28);
      ExtraEnd := Extra + U16(At + 30);
      if (Item.Size = $FFFFFFFF) or (Item.Packed_ = $FFFFFFFF) or (Item.Head = Int64($FFFFFFFF) + 1) then
      begin
        { The large numbers are in a part with the number 1. }
        while (Extra + 4 <= ExtraEnd) and (U16(Extra) <> 1) do
          Inc(Extra, 4 + U16(Extra + 2));
        if Extra + 4 > ExtraEnd then
          Refuse(rsBroken, 'The list of the archive is wrong.');
        Inc(Extra, 4);
        if Item.Size = $FFFFFFFF then
        begin
          Item.Size := U64(Extra);
          Inc(Extra, 8);
        end;
        if Item.Packed_ = $FFFFFFFF then
        begin
          Item.Packed_ := U64(Extra);
          Inc(Extra, 8);
        end;
        if Item.Head = Int64($FFFFFFFF) + 1 then
        begin
          Item.Head := U64(Extra) + 1;
          Inc(Extra, 8);
        end;
        if Extra > ExtraEnd then
          Refuse(rsBroken, 'The list of the archive is wrong.');
      end;
      if not (Item.Method in [0, 8]) then
        Refuse(rsUnsupported, 'The archive is packed in an unusual way.');
      CheckEntryName(Item.Name, U32(At + 38) shr 16);
      if Has(Item.Name) then
        Refuse(rsBadName, 'A name is in the archive twice.');
      Names.Add(Item.Name);
      Inc(Total, Item.Size);
      if Total > FMaxUnpacked then
        Refuse(rsTooLarge, Format('The file unpacks to more than %d MB.', [FMaxUnpacked div (1024 * 1024)]));
      Inc(At, 46 + U16(At + 28) + U16(At + 30) + U16(At + 32));
    end;
    if At <> ListEnd then
      Refuse(rsBroken, 'The list of the archive is wrong.');
    FReport.Add('entries', Count);
    FReport.Add('unpacked', Total);

    IsOffice := Has('[Content_Types].xml');
    Macros := '';
    Kind := 'zip';
    if Has('xl/workbook.xml') and IsOffice then
    begin
      Kind := 'xlsx';
      Macros := 'xlsm';
    end
    else if Has('word/document.xml') and IsOffice then
    begin
      Kind := 'docx';
      Macros := 'docm';
    end
    else if Has('ppt/presentation.xml') and IsOffice then
    begin
      Kind := 'pptx';
      Macros := 'pptm';
    end
    else if IsOffice then
    begin
      Kind := '';
      IsUnknown('This kind of document is not known.');
    end
    else if Has('mimetype') and Has('Contents/content.hpf') then
      Kind := 'hwpx'
    else if Has('mimetype') and Has('META-INF/container.xml') then
      Kind := 'epub'
    else if Has('mimetype') and Has('META-INF/manifest.xml') and Starts('PK'#3#4) and Starts('mimetype', 31) then
    begin
      { The type is the first thing in the file, and is not packed. }
      if Starts('application/vnd.oasis.opendocument.text', 39 + U16(29)) then Kind := 'odt'
      else if Starts('application/vnd.oasis.opendocument.spreadsheet', 39 + U16(29)) then Kind := 'ods'
      else if Starts('application/vnd.oasis.opendocument.presentation', 39 + U16(29)) then Kind := 'odp';
    end;
    IsOffice := Kind <> 'zip';
    HasMacros := False;
    if IsOffice then
      for I := 0 to Names.Count - 1 do
      begin
        Low := LowerCase(Names[I]);
        HasMacros := HasMacros or (ExtractFileName(Low) = 'vbaproject.bin') or
          (Pos('/macrosheets/', Low) > 0) or (Pos('/activex/', Low) > 0) or
          (Pos('scripts/', Low) = 1) and (Kind = 'hwpx') and (ExtractFileExt(Low) = '.js') or
          (Copy(Kind, 1, 2) = 'od') and ((Pos('basic/', Low) = 1) or (Pos('scripts/', Low) = 1));
      end;
    { With macros it is another type, which can be allowed. }
    if HasMacros and (Macros <> '') and Allows(Macros) then
    begin
      Kind := Macros;
      HasMacros := False;
    end;
    if Kind <> '' then
      IsA(Kind);
    if HasMacros then
      Refuse(rsActive, 'The document has macros.');

    Entries.Sort(@CompareEntries);
    At := 1;
    for I := 0 to Entries.Count - 1 do
    begin
      Item := TEntry(Entries[I]);
      { Files that share their bytes make a small archive endless. }
      if (Item.Head < At) or not Starts('PK'#3#4, Item.Head) then
        Refuse(rsBroken, 'The files of the archive do not fit together.');
      if (Part(Item.Head + 30, U16(Item.Head + 26)) <> Item.Name) or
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
        Used := 0;
        while Used < Item.Packed_ do
        begin
          { Not too much at once for the text of TakePart }
          Taken := Look(Item.Start + Used, Min(65536, Item.Packed_ - Used), P);
          TakePart(P, Taken);
          Inc(Used, Taken);
          Told(Item.Start + Used - 1);
        end;
      end
      else if (Item.Packed_ = 0) or not Unpack(Item.Start, Item.Packed_, True, @TakePart, Used) then
        Refuse(rsBroken, 'A file of the archive cannot be unpacked.');
      if (FCount <> Item.Size) or (FCrc <> Item.Crc) or (Used <> Item.Packed_) then
        Refuse(rsBroken, 'A file of the archive is not what its list says.');
      if Low = '.rels' then
        CheckRelations(FText);
      if (Item.Name = 'mimetype') and IsOffice and (Kind <> '') and
        (Trim(FText) <> FReport.Strings['type']) then
        Refuse(rsBroken, 'The document does not say what it is.');
      Told(At);
    end;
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
  I: Int64;
  More: Integer;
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
  IsA(Kind);
  if IsUtf8 then
    FReport.Add('charset', 'utf-8')
  else
    FReport.Add('charset', 'cp949');
  Result := True;
end;

{ The types that are only there on request. For most of them it only looks at the frame. }

{ What old Office and Hangul made: a small file system in a file. The names in it say what it is. }
procedure TChecker.CheckOle;
const
  { Numbers from here on are no sectors. }
  Last = $FFFFFFFA;
var
  Sector: Int64;
  { The sectors with the table that says which sector follows on which }
  Tables: array of LongWord;
  Names: TStringList;
  Name, Kind: string;
  Next, HeaderStart, RootStart, Flags: LongWord;
  At: Int64;
  I, J, K, Count, Size: Integer;
  Code: LongWord;

  function PlaceOf(Number: LongWord): Int64;
  begin
    Result := (Int64(Number) + 1) * Sector + 1;
    Need(Result, 1);
  end;

  function After(Number: LongWord): LongWord;
  var
    Index: Int64;
  begin
    Index := Number div (Sector div 4);
    if Index >= Length(Tables) then
      Refuse(rsBroken, 'The parts of the document do not fit together.');
    Result := U32(PlaceOf(Tables[Index]) + Int64(Number) mod (Sector div 4) * 4);
  end;

  function Has(const Name: string): Boolean;
  begin
    Result := Names.IndexOf(Name) >= 0;
  end;

begin
  Need(1, 512);
  if not (U16(31) in [9, 12]) then
    Refuse(rsBroken, 'The head of the document is wrong.');
  Sector := 1 shl U16(31);
  if U32(45) > FSize div Sector + 1 then
    Refuse(rsBroken, 'The head of the document is wrong.');
  SetLength(Tables, U32(45));
  Next := U32(69);
  I := 0;
  At := 77;
  J := 109;
  while I < Length(Tables) do
  begin
    if J = 0 then
    begin
      { Large documents have more of the list in sectors of their own. }
      if Next >= Last then
        Refuse(rsBroken, 'The parts of the document do not fit together.');
      At := PlaceOf(Next);
      J := Sector div 4 - 1;
      Next := U32(At + J * 4);
    end;
    Tables[I] := U32(At);
    Inc(I);
    Inc(At, 4);
    Dec(J);
  end;
  HeaderStart := Last;
  RootStart := Last;
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    Names.UseLocale := False;
    Names.Duplicates := dupIgnore;
    Next := U32(49);
    Count := 0;
    while Next < Last do
    begin
      Inc(Count);
      if Count > 20000 then
        Refuse(rsBroken, 'The list of the document has no end.');
      At := PlaceOf(Next);
      Need(At, Sector);
      for K := 0 to Sector div 128 - 1 do
      begin
        Size := U16(At + 64) div 2 - 1;
        if (Size > 0) and (Size < 32) and (FData[At + 66] <> #0) then
        begin
          Name := '';
          for J := 0 to Size - 1 do
          begin
            Code := U16(At + J * 2);
            if (Code >= 32) and (Code < 127) then
              Name := Name + Chr(Code)
            else
              Name := Name + '?';
          end;
          Names.Add(Name);
          if FData[At + 66] = #5 then
            RootStart := U32(At + 116)
          else if Name = 'FileHeader' then
            HeaderStart := U32(At + 116);
        end;
        Inc(At, 128);
      end;
      Next := After(Next);
    end;
    if Has('EncryptedPackage') then
      Refuse(rsEncrypted, 'The document is encrypted.');
    if Has('FileHeader') and (Has('BodyText') or Has('ViewText')) then Kind := 'hwp'
    else if Has('WordDocument') then Kind := 'doc'
    else if Has('Workbook') or Has('Book') then Kind := 'xls'
    else if Has('PowerPoint Document') then Kind := 'ppt'
    else
    begin
      IsUnknown('This kind of document is not known.');
      Exit;
    end;
    IsA(Kind);
    if Has('_VBA_PROJECT') or Has('VBA') or Has('_VBA_PROJECT_CUR') or Has('Macros') then
      Refuse(rsActive, 'The document has macros.');
    if Kind = 'hwp' then
    begin
      { The head is a small part, of 64 bytes, in the part that the root names. }
      At := Int64(HeaderStart) * 64;
      if At > FSize then
        Refuse(rsBroken, 'The parts of the document do not fit together.');
      Next := RootStart;
      while At >= Sector do
      begin
        if Next >= Last then Break;
        Next := After(Next);
        Dec(At, Sector);
      end;
      if Next >= Last then
        Refuse(rsBroken, 'The parts of the document do not fit together.');
      At := PlaceOf(Next) + At;
      if not Starts('HWP Document File', At) then
        Refuse(rsBroken, 'The document does not say what it is.');
      Flags := U32(At + 36);
      if Flags and $12 <> 0 then
        Refuse(rsEncrypted, 'The document is encrypted.');
      if Flags and 8 <> 0 then
        Refuse(rsActive, 'The document has scripts.');
    end;
  finally
    Names.Free;
  end;
end;

{ Films and pictures of Apple: boxes one after the other }
procedure TChecker.CheckBoxes;
var
  At, Size: Int64;
  Kind, Brands: RawByteString;
  HasIndex: Boolean;

  function Is_(const Names: array of string): Boolean;
  var
    Name: string;
    J: Integer;
  begin
    Result := False;
    for Name in Names do
    begin
      J := 1;
      while J < Length(Brands) do
      begin
        { Behind the first name is a number. }
        if J <> 5 then
          Result := Result or (Copy(Brands, J, 4) = Name);
        Inc(J, 4);
      end;
    end;
  end;

begin
  Size := Big32(1);
  if (Size < 16) or (Size > 1024) then
    Refuse(rsBroken, 'The head of the file is wrong.');
  Brands := Part(9, Size - 8);
  if Is_(['avif', 'avis']) then IsA('avif')
  else if Is_(['heic', 'heix', 'hevc', 'heim', 'heis', 'mif1', 'msf1']) then IsA('heic')
  else if Copy(Brands, 1, 4) = 'qt  ' then IsA('mov')
  else if (Copy(Brands, 1, 4) = 'M4A ') or (Copy(Brands, 1, 4) = 'M4B ') then IsA('m4a')
  else IsA('mp4');
  At := 1;
  HasIndex := False;
  while At <= FSize do
  begin
    Size := Big32(At);
    Kind := Part(At + 4, 4);
    if Size = 1 then
      Size := Int64(Big32(At + 8)) shl 32 or Big32(At + 12)
    else if Size = 0 then
      Size := FSize - At + 1;
    if Size < 8 then
      Refuse(rsBroken, 'The parts of the file do not fit together.');
    Need(At, Size);
    HasIndex := HasIndex or (Kind = 'moov') or (Kind = 'meta');
    Inc(At, Size);
    Told(At - 1);
  end;
  if not HasIndex then
    Refuse(rsBroken, 'The file has no list of what is in it.');
end;

procedure TChecker.CheckRiff(const Extension: string);
begin
  IsA(Extension);
  { Those of more than 4 GB have several parts, or no size at all. }
  if (U32(5) <> 0) and (U32(5) <> $FFFFFFFF) then
    Need(1, 8 + Int64(U32(5)));
end;

function TChecker.IsSvg: Boolean;
var
  Text: string;
  I: Integer;
begin
  Text := LowerCase(Part(1, 4096));
  if Copy(Text, 1, 3) = #$EF#$BB#$BF then
    Delete(Text, 1, 3);
  Text := TrimLeft(Text);
  I := Pos('<svg', Text);
  Result := (I > 0) and (Text[1] = '<') and ((I = 1) or (Text[2] in ['?', '!']));
end;

{ Browsers run what is in it, so there may be nothing to run and nothing to load. }
procedure TChecker.CheckSvg;
var
  Text, Tag, Name, Value: string;
  Start, Stop, At, I, Code: Integer;

  procedure NoScript;
  begin
    Refuse(rsActive, 'The picture has scripts, or loads something.');
  end;

begin
  IsA('svg');
  if FSize > 16 * 1024 * 1024 then
    Refuse(rsTooLarge, 'The picture is too large.');
  Text := LowerCase(Part(1, FSize));
  if Pos(#0, Text) > 0 then
    Refuse(rsBroken, 'The text of the picture cannot be read.');
  { Letters can also be written as numbers. }
  At := Pos('&#', Text);
  while At > 0 do
  begin
    Stop := Pos(';', Text, At);
    if (Stop = 0) or (Stop > At + 12) then
      Refuse(rsBroken, 'The text of the picture cannot be read.');
    Value := Copy(Text, At + 2, Stop - At - 2);
    if (Value <> '') and (Value[1] = 'x') then
      Value[1] := '$';
    if not TryStrToInt(Value, Code) then
      Refuse(rsBroken, 'The text of the picture cannot be read.');
    { One place stays for each, so that this takes no longer for a large file. }
    for I := At to Stop do
      Text[I] := #1;
    if (Code > 32) and (Code < 127) and not (Chr(Code) in ['<', '>', '"', '''']) then
      Text[At] := LowerCase(Chr(Code));
    At := Pos('&#', Text, Stop);
  end;
  { Browsers read over these inside of an address. }
  I := 0;
  for At := 1 to Length(Text) do
    if not (Text[At] in [#1..#8, #11, #12, #14..#31]) then
    begin
      Inc(I);
      Text[I] := Text[At];
    end;
  SetLength(Text, I);
  if (Pos('<!entity', Text) > 0) or (Pos('<!attlist', Text) > 0) or (Pos('<?xml-stylesheet', Text) > 0) or
    (Pos('@import', Text) > 0) or (Pos('\', Text) > 0) then
    NoScript;
  At := Pos('encoding=', Text);
  if (Copy(Text, 1, 5) = '<?xml') and (At > 0) and (At < Pos('?>', Text)) and
    (Copy(Text, At + 10, 5) <> 'utf-8') and (Copy(Text, At + 10, 8) <> 'us-ascii') then
    Refuse(rsUnsupported, 'The picture is not in UTF-8.');
  { What a style loads }
  At := Pos('url(', Text);
  while At > 0 do
  begin
    Value := TrimLeft(StringReplace(StringReplace(Copy(Text, At + 4, 40), '"', '', []), '''', '', []));
    Value := StringReplace(Value, '&quot;', '', []);
    if (Copy(Value, 1, 1) <> '#') and (Copy(Value, 1, 11) <> 'data:image/') and
      (Copy(Value, 1, 10) <> 'data:font/') then
      NoScript;
    At := Pos('url(', Text, At + 4);
  end;
  Start := Pos('<', Text);
  while Start > 0 do
  begin
    { A > may also be inside of quotes, where the tag goes on. }
    Stop := Start + 1;
    Value := '';
    while (Stop <= Length(Text)) and ((Text[Stop] <> '>') or (Value <> '')) do
    begin
      if Value = '' then
      begin
        if (Text[Stop] in ['"', '''']) and not (Text[Start + 1] in ['!', '?']) then Value := Text[Stop];
      end
      else if Text[Stop] = Value then
        Value := '';
      Inc(Stop);
    end;
    if Stop > Length(Text) then
      Refuse(rsBroken, 'The text of the picture has no end.');
    Tag := Copy(Text, Start + 1, Stop - Start - 1);
    I := 1;
    while (I <= Length(Tag)) and not (Tag[I] in [' ', #9, #10, #13, '/']) do
      Inc(I);
    Name := Copy(Tag, 1, I - 1);
    Name := Copy(Name, LastDelimiter(':', Name) + 1, MaxInt);
    case Name of
      'script', 'foreignobject', 'iframe', 'embed', 'object', 'handler', 'listener', 'audio', 'video': NoScript;
    end;
    Tag := StringReplace(StringReplace(StringReplace(StringReplace(Tag, #9, ' ', [rfReplaceAll]), #10, ' ',
      [rfReplaceAll]), #13, ' ', [rfReplaceAll]), '= ', '=', [rfReplaceAll]);
    if Pos('script:', StringReplace(Tag, ' ', '', [rfReplaceAll])) > 0 then
      NoScript;
    { Attributes such as onload }
    for I := 2 to Length(Tag) - 3 do
      if (Tag[I] = 'o') and (Tag[I + 1] = 'n') and (Tag[I - 1] in [' ', '/', '"', '''', ':']) then
      begin
        At := I + 2;
        while (At <= Length(Tag)) and (Tag[At] in ['a'..'z']) do
          Inc(At);
        while (At <= Length(Tag)) and (Tag[At] = ' ') do
          Inc(At);
        if (At > I + 2) and (At <= Length(Tag)) and (Tag[At] = '=') then
          NoScript;
      end;
    { What it loads. Links that people click on are fine. }
    if (Name <> 'a') and (Name <> '') and not (Name[1] in ['!', '?']) then
    begin
      At := Pos('href', Tag);
      while At > 0 do
      begin
        Value := TrimLeft(Copy(Tag, At + 4, 40));
        if Copy(Value, 1, 1) = '=' then
        begin
          Value := TrimLeft(Copy(TrimLeft(Copy(Value, 2, 40)), 2, 40));
          if (Copy(Value, 1, 1) <> '#') and ((Copy(Value, 1, 11) <> 'data:image/') or
            (Copy(Value, 12, 3) = 'svg')) then
            NoScript;
        end;
        At := Pos('href', Tag, At + 4);
      end;
    end;
    Start := Pos('<', Text, Stop);
  end;
end;

{ Returns False for a file that looks like none of them }
function TChecker.CheckOthers: Boolean;
var
  Kind: string;
begin
  Result := True;
  Kind := LowerCase(Copy(ExtractFileExt(FName), 2, MaxInt));
  if Starts(#$D0#$CF#$11#$E0#$A1#$B1#$1A#$E1) then CheckOle
  else if Starts('ftyp', 5) then CheckBoxes
  else if Starts('RIFF') and Starts('WAVE', 9) then CheckRiff('wav')
  else if Starts('RIFF') and Starts('AVI ', 9) then CheckRiff('avi')
  else if Starts(#$1A#$45#$DF#$A3) then
  begin
    if Pos('webm', Part(1, 64)) > 0 then IsA('webm')
    else IsA('mkv');
  end
  else if Starts('II*'#0) or Starts('MM'#0'*') or Starts('II+'#0) or Starts('MM'#0'+') then IsA('tiff')
  else if Starts(#0#0#1#0) and (Kind = 'ico') then IsA('ico')
  else if Starts('7z'#$BC#$AF#$27#$1C) then IsA('7z')
  else if Starts('Rar!'#$1A#7) then IsA('rar')
  else if Starts(#$1F#$8B#8) then IsA('gz')
  else if Starts('ustar', 258) then IsA('tar')
  else if Starts('OggS'#0) then IsA('ogg')
  else if Starts('fLaC'#0) then IsA('flac')
  else if Starts('ID3') and (FSize > 10) and (FData[4] < #5) or
    (Kind = 'mp3') and Starts(#$FF) and (FSize > 4) and (Ord(FData[2]) and $E6 = $E2) then IsA('mp3')
  else if Starts('MZ') and (Pos(#0, Part(1, 64)) > 0) then IsA('exe')
  else if Starts(#$7F'ELF') then IsA('elf')
  else if Starts(#$CF#$FA#$ED#$FE) or Starts(#$CE#$FA#$ED#$FE) then IsA('macho')
  { Programs for several processors, and those for Java, begin with the same bytes. }
  else if Starts(#$CA#$FE#$BA#$BE) then
    if Big32(5) < 40 then IsA('macho')
    else IsA('class')
  else if Starts(#0'asm') then IsA('wasm')
  else if IsSvg then CheckSvg
  else Result := False;
end;

function TChecker.Run(const Settings: string): string;
begin
  try
    if Settings <> '' then
      TakeSettings(Settings);
    if FSize = 0 then
      Refuse(rsEmpty, 'The file is empty.');
    if Starts(#$89'PNG'#13#10#$1A#10) then CheckPng
    else if Starts(#$FF#$D8#$FF) then CheckJpeg
    else if Starts('GIF87a') or Starts('GIF89a') then CheckGif
    else if Starts('RIFF') and Starts('WEBP', 9) then CheckWebp
    else if Starts('%PDF-') then CheckPdf
    else if Starts('PK'#3#4) then CheckZip
    else if Starts('BM') and (FSize > 54) and (FData[7] = #0) and (FData[8] = #0) then CheckBmp
    else if not CheckOthers and not CheckText then
      IsUnknown('This type of file is not known.');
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

function CheckFile(const Settings: string; Size: Int64; Read: TReadPart; Progress: TCheckProgress): string;
var
  Checker: TChecker;
begin
  Checker := TChecker.Create(Size, Read, Progress);
  try
    Result := Checker.Run(Settings);
  finally
    Checker.Free;
  end;
end;

type
  TMemoryFile = class
    Data: RawByteString;
    procedure Read(Offset: Int64; out Buffer; Count: Integer);
  end;

procedure TMemoryFile.Read(Offset: Int64; out Buffer; Count: Integer);
begin
  if (Offset < 0) or (Count < 0) or (Offset + Count > Length(Data)) then
    raise ERangeError.Create('The file has no such part.');
  Move(Data[Offset + 1], Buffer, Count);
end;

function CheckUpload(const Name: string; const Data: RawByteString; Progress: TCheckProgress): string;
var
  Whole: TMemoryFile;
  Checker: TChecker;
begin
  Whole := TMemoryFile.Create;
  Checker := nil;
  try
    Whole.Data := Data;
    Checker := TChecker.Create(Length(Data), @Whole.Read, Progress);
    { It need not be UTF-8, as JSON is. }
    Checker.FName := Name;
    Result := Checker.Run('');
  finally
    Checker.Free;
    Whole.Free;
  end;
end;

end.
