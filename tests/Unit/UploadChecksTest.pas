{ Files as they should be, and the same ones after somebody has worked on them }
unit UploadChecksTest;

interface

uses
  SysUtils, Classes, TestFramework, UploadChecks;

type
  TUploadChecksTest = class(TTestCase)
  private
    procedure Good(const Name: string; const Data: RawByteString; const Extension: string);
    procedure Bad(const Name: string; const Data: RawByteString; const Reason: string);
  published
    procedure TestPictures;
    procedure TestBrokenPictures;
    procedure TestTooManyPixels;
    procedure TestFileBehindThePicture;
    procedure TestPhonePicture;
    procedure TestPdf;
    procedure TestPdfThatDoesSomething;
    procedure TestPdfWithHiddenObjects;
    procedure TestArchive;
    procedure TestArchiveThatLies;
    procedure TestNamesInArchives;
    procedure TestArchiveThatGrows;
    procedure TestOffice;
    procedure TestOfficeWithMore;
    procedure TestText;
    procedure TestOthers;
    procedure TestSettings;
    procedure TestTypesOnRequest;
    procedure TestSvg;
    procedure TestOldDocuments;
    procedure TestMacrosOnRequest;
    procedure TestLargeArchive;
    procedure TestReadsOnlyWhatItNeeds;
    procedure TestEveryCutIsNoCrash;
    procedure TestProgress;
  end;

{ A picture of so many pixels, as BMP, GIF, JPEG or PNG }
function MakePicture(const Kind: string; Width: Integer = 40; Height: Integer = 30): RawByteString;

type
  { A film of 100 GB, whose list is at the end. Only the ends are more than zeros. }
  TFilm = class
  private
    FHead, FTail: RawByteString;
  public
    Size, Given: Int64;
    constructor Create;
    procedure Read(Offset: Int64; out Buffer; Count: Integer);
    function Part(Offset: Int64; Count: Integer): RawByteString;
  end;

implementation

uses
  Math, FPImage, FPWriteBMP, FPWriteJPEG, FPWritePNG, fpjson, jsonparser, paszlib;

const
  Rels = '<Relationships><Relationship Id="r1" Type="http://schemas.openxmlformats.org/' +
    'officeDocument/2006/relationships/%s" Target="http://example.com/x" TargetMode="%s"/></Relationships>';
  { A GIF of one pixel }
  Gif: RawByteString = 'GIF89a'#1#0#1#0#$80#0#0#0#0#0#255#255#255','#0#0#0#0#1#0#1#0#0#2#2'D'#1#0';';

var
  Told: Integer;
  ToldOnlyMore: Boolean;

function MakePicture(const Kind: string; Width, Height: Integer): RawByteString;
var
  Image: TFPMemoryImage;
  Writer: TFPCustomImageWriter;
  Stream: TStringStream;
  X, Y: Integer;
begin
  if Kind = 'bmp' then Writer := TFPWriterBMP.Create
  else if Kind = 'jpg' then Writer := TFPWriterJPEG.Create
  else Writer := TFPWriterPNG.Create;
  Image := TFPMemoryImage.Create(Width, Height);
  Stream := TStringStream.Create('');
  try
    for Y := 0 to Height - 1 do
      for X := 0 to Width - 1 do
        Image.Colors[X, Y] := FPColor(X * 1111 mod 65536, Y * 777 mod 65536, 9999);
    Image.SaveToStream(Stream, Writer);
    Result := Stream.DataString;
  finally
    Stream.Free;
    Image.Free;
    Writer.Free;
  end;
end;

function Little(Value: LongWord; Count: Integer): RawByteString;
begin
  Result := '';
  while Count > 0 do
  begin
    Result := Result + AnsiChar(Value and $FF);
    Value := Value shr 8;
    Dec(Count);
  end;
end;

function Deflated(const Text: RawByteString): RawByteString;
var
  Size: Cardinal;
begin
  Size := Length(Text) + Length(Text) div 100 + 100;
  SetLength(Result, Size);
  if compress(PAnsiChar(Result), Size, PAnsiChar(Text), Length(Text)) <> Z_OK then
    raise Exception.Create('compress');
  SetLength(Result, Size);
end;

{ Names and texts in turn. Mode is that of Unix, Flags those of each file, and More is added to
  the sizes in the list. }
function MakeZip(const Items: array of RawByteString; Mode: LongWord = 0; Flags: LongWord = 0;
  More: Integer = 0): RawByteString;
var
  List, Text, Data, Head: RawByteString;
  I: Integer;
begin
  Result := '';
  List := '';
  I := 0;
  while I < High(Items) do
  begin
    Text := Items[I + 1];
    Data := Deflated(Text);
    { Without the head and the sum of zlib }
    Data := Copy(Data, 3, Length(Data) - 6);
    Head := Little(20, 2) + Little(Flags, 2) + Little(8, 2) + Little(0, 4) +
      Little(crc32(crc32(0, nil, 0), PAnsiChar(Text), Length(Text)), 4) + Little(Length(Data), 4) +
      Little(Length(Text) + More, 4) + Little(Length(Items[I]), 2) + Little(0, 2);
    List := List + 'PK'#1#2 + Little($31E, 2) + Head + Little(0, 6) + Little(Mode shl 16, 4) +
      Little(Length(Result), 4) + Items[I];
    Result := Result + 'PK'#3#4 + Head + Items[I] + Data;
    Inc(I, 2);
  end;
  I := Length(Items) div 2;
  Result := Result + List + 'PK'#5#6 + Little(0, 4) + Little(I, 2) + Little(I, 2) +
    Little(Length(List), 4) + Little(Length(Result), 4) + Little(0, 2);
end;

function MakeXlsx(const Name, Text: RawByteString): RawByteString;
begin
  Result := MakeZip(['[Content_Types].xml', '<Types/>', 'xl/workbook.xml', '<workbook/>', Name, Text]);
end;

function MakePdf(const Middle: RawByteString): RawByteString;
begin
  Result := '%PDF-1.7'#10'1 0 obj <</Type /Catalog /Pages 2 0 R>> endobj'#10 + Middle +
    #10'startxref'#10'9'#10'%%EOF'#10;
end;

function MakeObjects(const Text: RawByteString): RawByteString;
begin
  Result := MakePdf('3 0 obj <</Type /ObjStm /Filter /FlateDecode>> stream'#13#10 + Deflated(Text) +
    #10'endstream endobj');
end;

{ The answer of CheckFile, as Extension or the reason }
type
  TMemory = class
    Data: RawByteString;
    procedure Read(Offset: Int64; out Buffer; Count: Integer);
  end;

procedure TMemory.Read(Offset: Int64; out Buffer; Count: Integer);
begin
  if (Offset < 0) or (Count < 1) or (Offset + Count > Length(Data)) then
    raise ERangeError.Create('It reads what is not there.');
  Move(Data[Offset + 1], Buffer, Count);
end;

function With_(const Allow, Block, Name: string; const Data: RawByteString): string;
var
  Memory: TMemory;
  Json: TJSONObject;
begin
  Memory := TMemory.Create;
  Json := TJSONObject.Create(['name', Name, 'allow', Allow, 'block', Block]);
  try
    Memory.Data := Data;
    Result := CheckFile(Json.AsJSON, Length(Data), Memory.Read);
    FreeAndNil(Json);
    Json := GetJSON(Result) as TJSONObject;
    if Json.Get('ok', False) then
      Result := Json.Get('extension', '')
    else
      Result := Json.Get('reason', '');
  finally
    Json.Free;
    Memory.Free;
  end;
end;

function Big(Value: LongWord): RawByteString;
begin
  Result := AnsiChar(Value shr 24) + AnsiChar(Value shr 16 and $FF) + AnsiChar(Value shr 8 and $FF) +
    AnsiChar(Value and $FF);
end;

{ An archive with the other end that there is beyond 4 GB. Count is what the usual end says. }
function MakeWideZip(Count: Integer = $FFFF): RawByteString;
var
  Start, Stop: Integer;

  function Wide(Value: Integer): RawByteString;
  begin
    Result := Little(Value, 4) + Little(0, 4);
  end;

begin
  Result := MakeZip(['a', 'hello', 'b', 'world']);
  Stop := Pos('PK'#5#6, Result) - 1;
  Start := Pos('PK'#1#2, Result) - 1;
  Result := Copy(Result, 1, Stop) + 'PK'#6#6 + Wide(44) + Little($2D, 4) + Wide(0) + Wide(2) + Wide(2) +
    Wide(Stop - Start) + Wide(Start) + 'PK'#6#7 + Little(0, 4) + Wide(Stop) + Little(1, 4) +
    'PK'#5#6 + Little(0, 4) + Little(Count, 2) + Little(Count, 2) + StringOfChar(#$FF, 8) + Little(0, 2);
end;

{ An old document: a head, the table of sectors, the list with these names, and small parts }
function MakeOle(const Names: array of string; const Header: RawByteString): RawByteString;
var
  I: Integer;
  Letter: Char;
  Item: RawByteString;
begin
  Result := #$D0#$CF#$11#$E0#$A1#$B1#$1A#$E1 + StringOfChar(#0, 16) + Little($3E, 2) + Little(3, 2) +
    Little($FFFE, 2) + Little(9, 2) + Little(6, 2) + StringOfChar(#0, 10) + Little(1, 4) + Little(1, 4) +
    Little(0, 4) + Little(4096, 4) + Little($FFFFFFFE, 4) + Little(0, 4) + Little($FFFFFFFE, 4) +
    Little(0, 4) + Little(0, 4) + StringOfChar(#$FF, 108 * 4);
  Result := Result + Little($FFFFFFFD, 4) + Little($FFFFFFFE, 4) + Little($FFFFFFFE, 4) +
    StringOfChar(#$FF, 125 * 4);
  for I := -1 to 2 do
  begin
    Item := '';
    if I < 0 then
      for Letter in 'Root Entry' do
        Item := Item + Letter + #0
    else if I <= High(Names) then
      for Letter in Names[I] do
        Item := Item + Letter + #0;
    Item := Item + StringOfChar(#0, 64 - Length(Item)) + Little(Length(Item) + 2, 2);
    if I < 0 then
      Item := Item + #5
    else if I <= High(Names) then
      Item := Item + #2
    else
      Item := Item + #0;
    Item := Item + StringOfChar(#0, 49);
    if I < 0 then
      Item := Item + Little(2, 4)
    else
      Item := Item + Little(0, 4);
    Result := Result + Item + StringOfChar(#0, 8);
  end;
  Result := Result + Header + StringOfChar(#0, 512 - Length(Header));
end;

function HwpHead(Flags: LongWord): RawByteString;
begin
  Result := 'HWP Document File' + StringOfChar(#0, 15) + Little($05000300, 4) + Little(Flags, 4);
end;

{ TFilm }

constructor TFilm.Create;
const
  Middle: Int64 = Int64(100) * 1024 * 1024 * 1024;
begin
  inherited Create;
  FHead := Big(16) + 'ftypisom'#0#0#2#0 + Big(1) + 'mdat' + Big(Middle shr 32) + Big(Middle and $FFFFFFFF);
  FTail := Big(16) + 'moov12345678';
  Size := 16 + Middle + Length(FTail);
end;

procedure TFilm.Read(Offset: Int64; out Buffer; Count: Integer);
var
  Text: RawByteString;
begin
  Text := Part(Offset, Count);
  Move(Text[1], Buffer, Count);
end;

function TFilm.Part(Offset: Int64; Count: Integer): RawByteString;
var
  I: Integer;
begin
  Inc(Given, Count);
  Result := StringOfChar(#0, Count);
  if Offset < Length(FHead) then
    for I := Offset + 1 to Length(FHead) do
      Result[I - Offset] := FHead[I];
  for I := 1 to Length(FTail) do
    if (Size - Length(FTail) + I > Offset) and (Size - Length(FTail) + I <= Offset + Count) then
      Result[Size - Length(FTail) + I - Offset] := FTail[I];
end;

procedure Tell(Percent: Integer);
begin
  ToldOnlyMore := ToldOnlyMore and (Percent >= Told) and (Percent <= 100);
  Told := Percent;
end;

{ The sums of a PNG, so that a changed one gets further than to them }
procedure MendPng(var Data: RawByteString);
var
  At, Size: Int64;
  Sum: LongWord;
begin
  At := 9;
  while At + 11 <= Length(Data) do
  begin
    Size := Ord(Data[At]) shl 24 or Ord(Data[At + 1]) shl 16 or Ord(Data[At + 2]) shl 8 or Ord(Data[At + 3]);
    if At + 11 + Size > Length(Data) then Exit;
    Sum := crc32(crc32(0, nil, 0), @Data[At + 4], Size + 4);
    Data[At + 8 + Size] := AnsiChar(Sum shr 24);
    Data[At + 9 + Size] := AnsiChar(Sum shr 16 and $FF);
    Data[At + 10 + Size] := AnsiChar(Sum shr 8 and $FF);
    Data[At + 11 + Size] := AnsiChar(Sum and $FF);
    Inc(At, 12 + Size);
  end;
end;

{ TUploadChecksTest }

procedure TUploadChecksTest.Good(const Name: string; const Data: RawByteString; const Extension: string);
var
  Json: TJSONObject;
begin
  Json := GetJSON(CheckUpload(Name, Data)) as TJSONObject;
  try
    Check(Json.Get('ok', False), Name + ': ' + Json.AsJSON);
    CheckEquals(Extension, Json.Get('extension', ''), Name);
  finally
    Json.Free;
  end;
end;

procedure TUploadChecksTest.Bad(const Name: string; const Data: RawByteString; const Reason: string);
var
  Json: TJSONObject;
begin
  Json := GetJSON(CheckUpload(Name, Data)) as TJSONObject;
  try
    CheckFalse(Json.Get('ok', True), Name + ': ' + Json.AsJSON);
    CheckEquals(Reason, Json.Get('reason', ''), Name + ': ' + Json.AsJSON);
  finally
    Json.Free;
  end;
end;

procedure TUploadChecksTest.TestPictures;
var
  Json: TJSONObject;
begin
  { The name does not matter. }
  Good('a.txt', MakePicture('png'), 'png');
  Good('a.png', MakePicture('jpg'), 'jpg');
  Good('a', MakePicture('bmp'), 'bmp');
  Good('a', Gif, 'gif');
  Good('a', 'RIFF'#22#0#0#0'WEBPVP8L'#10#0#0#0'/'#9#$40#1#0'12345', 'webp');
  Json := GetJSON(CheckUpload('a', MakePicture('jpg', 41, 17))) as TJSONObject;
  try
    CheckEquals(41, Json.Get('width', 0));
    CheckEquals(17, Json.Get('height', 0));
    CheckEquals('image/jpeg', Json.Get('type', ''));
  finally
    Json.Free;
  end;
end;

procedure TUploadChecksTest.TestBrokenPictures;
var
  Data: RawByteString;
begin
  for Data in TArray<RawByteString>.Create(MakePicture('png'), MakePicture('jpg'), MakePicture('bmp'), Gif) do
    Bad('cut', Copy(Data, 1, Length(Data) * 9 div 10), rsBroken);
  Data := MakePicture('png');
  Data[Length(Data) div 2] := AnsiChar(Ord(Data[Length(Data) div 2]) xor 1);
  Bad('changed', Data, rsBroken);
  Bad('head only', Copy(MakePicture('jpg'), 1, 20) + #$FF#$D9, rsBroken);
end;

procedure TUploadChecksTest.TestTooManyPixels;
var
  Data: RawByteString;
begin
  Bad('gif', 'GIF89a'#$FF#$FF#$FF#$FF#0#0#0';', rsTooLarge);
  { The product of the two is no longer a number of 64 bits. }
  Data := MakePicture('png');
  FillChar(Data[17], 8, $FF);
  MendPng(Data);
  Bad('png', Data, rsTooLarge);
end;

procedure TUploadChecksTest.TestFileBehindThePicture;
var
  Kind: string;
begin
  for Kind in TArray<string>.Create('png', 'jpg', 'bmp') do
  begin
    Bad(Kind, MakePicture(Kind) + MakeZip(['a', 'b']), rsHidden);
    Bad(Kind, MakePicture(Kind) + '<?PHP echo 1;', rsHidden);
    Bad(Kind, MakePicture(Kind) + MakePdf(''), rsHidden);
  end;
end;

procedure TUploadChecksTest.TestPhonePicture;
begin
  { Another picture for the depth, and marks of the maker }
  Good('phone', MakePicture('jpg') + MakePicture('jpg') + 'SEFT', 'jpg');
end;

procedure TUploadChecksTest.TestPdf;
begin
  Good('a.pdf', MakePdf(''), 'pdf');
  Good('a.pdf', MakePdf('3 0 obj <</URI (http://example.com/launch)>> endobj'), 'pdf');
  Good('a.pdf', MakeObjects('4 0 <</Type /Page>>'), 'pdf');
  Bad('a.pdf', Copy(MakePdf(''), 1, 60), rsBroken);
  Bad('a.pdf', MakePdf('') + MakeZip(['a', 'b']), rsHidden);
end;

procedure TUploadChecksTest.TestPdfThatDoesSomething;
begin
  Bad('script', MakePdf('3 0 obj <</S /JavaScript /JS (x)>> endobj'), rsActive);
  Bad('other letters', MakePdf('3 0 obj <</S /J#61v#61Script /JS (x)>> endobj'), rsActive);
  Bad('program', MakePdf('3 0 obj <</S/Launch/F(x)>> endobj'), rsActive);
  Bad('file', MakePdf('3 0 obj <</Type/EmbeddedFile>> endobj'), rsActive);
  Bad('password', MakePdf('trailer <</Encrypt 3 0 R>>'), rsEncrypted);
end;

procedure TUploadChecksTest.TestPdfWithHiddenObjects;
var
  I: Integer;
begin
  Bad('packed', MakeObjects('4 0 <</S /JavaScript /JS (x)>>'), rsActive);
  Bad('at the end', MakeObjects('4 0 <</S /JavaScript'), rsActive);
  { The name lies in two parts of 64 KB. }
  for I := 65520 to 65540 do
    if I mod 5 = 0 then
      Bad('in two parts', MakeObjects(StringOfChar('x', I) + '/JavaScript' + StringOfChar(' ', 200)), rsActive);
  Bad('unusual', MakePdf('3 0 obj <</Type /ObjStm /Filter /ASCIIHexDecode>> stream'#10'414243>'#10 +
    'endstream endobj'), rsBroken);
end;

procedure TUploadChecksTest.TestArchive;
begin
  Good('a.zip', MakeZip(['a/b.txt', 'hello', '가.txt', StringOfChar('x', 200000)]), 'zip');
  Bad('a.zip', Copy(MakeZip(['a', 'b']), 1, 60), rsBroken);
  Bad('a.zip', MakeZip(['a', 'b'], 0, 1), rsEncrypted);
end;

procedure TUploadChecksTest.TestArchiveThatLies;
var
  Data: RawByteString;
  At: Integer;
begin
  Bad('size', MakeZip(['a', 'hello'], 0, 0, 1), rsBroken);
  { The names are different at the file and in the list. }
  Data := MakeZip(['name1', 'hello']);
  Data[Pos('name1', Data)] := 'g';
  Bad('name', Data, rsBroken);
  { Two files in the list are one in the archive. }
  Data := MakeZip(['aa', 'hello', 'ab', 'hello']);
  At := Pos('PK'#1#2, Data);
  At := Pos('PK'#1#2, Data, At + 1);
  FillChar(Data[At + 42], 4, 0);
  Bad('twice', Data, rsBroken);
end;

procedure TUploadChecksTest.TestNamesInArchives;
var
  Name: RawByteString;
begin
  for Name in TArray<RawByteString>.Create('../a', 'a/../../b', '/etc/a', 'a\..\..\b', 'C:\a', 'a'#0'b') do
    Bad(Name, MakeZip([Name, 'x']), rsBadName);
  Bad('link', MakeZip(['a', '/etc/passwd'], $A1FF), rsBadName);
  Bad('twice', MakeZip(['a', 'x', 'A', 'y']), rsBadName);
end;

procedure TUploadChecksTest.TestArchiveThatGrows;
var
  Big: RawByteString;
begin
  Big := StringOfChar(#0, 90 * 1024 * 1024);
  Bad('large', MakeZip(['a', Big, 'b', Big, 'c', Big]), rsTooLarge);
  { The list says that it is small. }
  Bad('hidden', MakeZip(['a', Big], 0, 0, 1 - Length(Big)), rsBroken);
end;

procedure TUploadChecksTest.TestOffice;
begin
  Good('a.zip', MakeXlsx('xl/a.xml', '<a/>'), 'xlsx');
  Good('a.docx', MakeZip(['[Content_Types].xml', '<Types/>', 'word/document.xml', '<a/>']), 'docx');
  Good('a.pptx', MakeZip(['[Content_Types].xml', '<Types/>', 'ppt/presentation.xml', '<a/>']), 'pptx');
  Good('a.hwpx', MakeZip(['mimetype', 'application/hwp+zip', 'Contents/content.hpf', '<a/>']), 'hwpx');
  Good('link', MakeXlsx('xl/_rels/a.xml.rels', Format(Rels, ['hyperlink', 'External'])), 'xlsx');
  { It is only a zip, whatever it is called. }
  Good('a.xlsx', MakeZip(['a', 'b']), 'zip');
end;

procedure TUploadChecksTest.TestOfficeWithMore;
begin
  Bad('macro', MakeXlsx('xl/vbaProject.bin', 'x'), rsActive);
  Bad('old macro', MakeXlsx('xl/macrosheets/sheet1.xml', 'x'), rsActive);
  Bad('entity', MakeXlsx('xl/a.xml', '<!DOCTYPE a [<!ENTITY b "c">]><a/>'), rsActive);
  Bad('entity in UTF-16', MakeXlsx('xl/a.xml', #$FF#$FE'<'#0'!'#0'D'#0'O'#0'C'#0'T'#0'Y'#0'P'#0'E'#0), rsActive);
  Bad('entity in two parts', MakeXlsx('xl/a.xml', StringOfChar(' ', 65533) + '<!DOCTYPE a>'), rsActive);
  Bad('template', MakeXlsx('word/_rels/a.xml.rels', Format(Rels, ['attachedTemplate', 'External'])), rsActive);
  Bad('other letters', MakeXlsx('word/_rels/a.xml.rels', Format(Rels, ['attachedTemplate', '&#x45;xternal'])),
    rsActive);
end;

procedure TUploadChecksTest.TestText;
begin
  Good('a.csv', '이름,값'#13#10'가,1'#10, 'csv');
  Good('a.TXT', #$EF#$BB#$BF'가', 'txt');
  Good('korean.csv', #$C0#$CC#$B8#$A7',1', 'csv');
  Bad('a.txt', 'a'#0'b', rsUnsupported);
  Bad('a.txt', 'a'#$FF#$FF, rsUnsupported);
  { Browsers would run it. }
  Bad('a.html', '<p>hello</p>', rsUnsupported);
end;

procedure TUploadChecksTest.TestOthers;
begin
  Bad('a.txt', '', rsEmpty);
  Bad('a.exe', 'MZ'#0#1, rsNotAllowed);
  Bad('a.jpg', '<script>alert(1)</script>', rsUnsupported);
end;

procedure TUploadChecksTest.TestSettings;
var
  Png: RawByteString;
begin
  Png := MakePicture('png');
  CheckEquals('png', With_('default', '', 'a', Png));
  CheckEquals('png', With_('images', '', 'a', Png));
  CheckEquals('png', With_('PDF, png', '', 'a', Png));
  CheckEquals(rsNotAllowed, With_('pdf', '', 'a', Png));
  CheckEquals(rsNotAllowed, With_('', '', 'a', Png));
  CheckEquals(rsNotAllowed, With_('default', 'png', 'a', Png));
  CheckEquals(rsNotAllowed, With_('png', 'images', 'a', Png));
  CheckEquals(rsNotAllowed, With_('*', 'png', 'a', Png));
  CheckEquals(rsSettings, With_('pgn', '', 'a', Png));
  CheckEquals(rsSettings, With_('default', 'exee', 'a', Png));
  { What it is decides, and not its name. }
  CheckEquals(rsNotAllowed, With_('jpg', '', 'a.jpg', Png));
  CheckEquals(rsUnsupported, With_('default', '', 'a.xyz', 'a'#0'b'));
  CheckEquals('bin', With_('*', '', 'a.xyz', 'a'#0'b'));
  CheckEquals('bin', With_('*', '', 'a.html', '<p>hello</p>'));
  CheckEquals(rsUnsupported, With_('*', 'bin', 'a.xyz', 'a'#0'b'));
  { All types, but not broken ones }
  CheckEquals(rsBroken, With_('*', '', 'a', Copy(Png, 1, 100)));
  Check(Pos('"settings"', CheckFile('{"allow": 1}', 5, nil)) > 0);
  Check(Pos('"settings"', CheckFile('{"other": ""}', 5, nil)) > 0);
  Check(Pos('"settings"', CheckFile('[', 5, nil)) > 0);
end;

procedure TUploadChecksTest.TestTypesOnRequest;

  procedure Look(const Extension, Name: string; const Data: RawByteString);
  begin
    CheckEquals(rsNotAllowed, With_('default', '', Name, Data));
    CheckEquals(Extension, With_(Extension, '', Name, Data));
  end;

begin
  Look('mp4', 'a', Big(16) + 'ftypisom'#0#0#0#0 + Big(8) + 'moov');
  Look('heic', 'a', Big(20) + 'ftypmif1'#0#0#0#0'heic' + Big(8) + 'meta');
  Look('avif', 'a', Big(20) + 'ftypmif1'#0#0#0#0'avif' + Big(8) + 'meta');
  Look('exe', 'a.txt', 'MZ'#0#1);
  Look('elf', 'a', #$7F'ELF');
  Look('gz', 'a', #$1F#$8B#8);
  Look('mp3', 'a.mp3', #$FF#$FB#$90#0#0);
  CheckEquals(rsBroken, With_('*', '', 'a', Big(16) + 'ftypisom'#0#0#0#0 + Big(80) + 'moov'));
  CheckEquals(rsBroken, With_('*', '', 'a', Big(16) + 'ftypisom'#0#0#0#0));
end;

procedure TUploadChecksTest.TestSvg;
var
  Middle: string;
begin
  CheckEquals(rsNotAllowed, With_('images', '', 'a.svg', '<svg/>'));
  for Middle in TArray<string>.Create('', '<a href="https://example.com">x</a>', '<use href="#a"/>',
    '<text>turn on x = 1</text>', '<g fill="url(#a)"/>', '<image href="data:image/png;base64,AA"/>') do
    CheckEquals('svg', With_('svg', '', 'a', '<?xml version="1.0"?><svg xmlns="x">' + Middle + '</svg>'), Middle);
  for Middle in TArray<string>.Create('<script>1</script>', '<x:SCRIPT/>', '<g onload="x"/>',
    '<g/onload=x>', '<g a=">" onclick = "x"/>', '<a href="java&#x73;cript:x"/>', '<a href="java&#10;script:x"/>',
    '<image href="http://example.com/a"/>', '<style>@import "x"</style>', '<g fill="url( ''http://x'')"/>',
    '<foreignObject/>', '<image href="data:image/svg+xml,x"/>') do
    CheckEquals(rsActive, With_('svg', '', 'a', '<svg xmlns="x">' + Middle + '</svg>'), Middle);
end;

procedure TUploadChecksTest.TestOldDocuments;
var
  Hwp: RawByteString;
begin
  Hwp := MakeOle(['FileHeader', 'BodyText'], HwpHead(1));
  CheckEquals(rsNotAllowed, With_('default', '', 'a', Hwp));
  CheckEquals('hwp', With_('hwp', '', 'a', Hwp));
  CheckEquals(rsEncrypted, With_('hwp', '', 'a', MakeOle(['FileHeader', 'BodyText'], HwpHead(3))));
  CheckEquals(rsBroken, With_('hwp', '', 'a', MakeOle(['FileHeader', 'BodyText'], 'x')));
  CheckEquals('doc', With_('documents', '', 'a', MakeOle(['WordDocument'], '')));
  CheckEquals('xls', With_('documents', '', 'a', MakeOle(['Workbook'], '')));
  CheckEquals(rsActive, With_('documents', '', 'a', MakeOle(['Workbook', '_VBA_PROJECT_CUR'], '')));
  CheckEquals(rsEncrypted, With_('*', '', 'a', MakeOle(['EncryptedPackage'], '')));
  CheckEquals('bin', With_('*', '', 'a', MakeOle(['Other'], '')));
  { The list leads back to itself. }
  Hwp[512 + 5] := #1;
  Hwp[512 + 6] := #0;
  Hwp[512 + 7] := #0;
  Hwp[512 + 8] := #0;
  CheckEquals(rsBroken, With_('hwp', '', 'a', Hwp));
end;

procedure TUploadChecksTest.TestMacrosOnRequest;
var
  Data: RawByteString;
begin
  Data := MakeXlsx('xl/vbaProject.bin', 'x');
  CheckEquals(rsActive, With_('default', '', 'a', Data));
  CheckEquals('xlsm', With_('default,xlsm', '', 'a', Data));
  CheckEquals(rsActive, With_('*', 'macros', 'a', Data));
end;

procedure TUploadChecksTest.TestLargeArchive;
begin
  Good('a', MakeWideZip, 'zip');
  { The two ends say different things. }
  Bad('a', MakeWideZip(1), rsBroken);
end;

procedure TUploadChecksTest.TestReadsOnlyWhatItNeeds;
var
  Film: TFilm;
begin
  Film := TFilm.Create;
  try
    Check(Pos('"ok" : true', CheckFile('{"allow": "video"}', Film.Size, Film.Read)) > 0);
    Check(Film.Given < 3 * 1024 * 1024, IntToStr(Film.Given));
  finally
    Film.Free;
  end;
end;

{ The file after some accidents: other bytes, sizes that are far too large, and parts that are
  missing, twice there, or at another place }
function Damaged(const Data: RawByteString): RawByteString;
const
  Sizes: array[0..6] of LongWord = (0, 1, $7FFFFFFF, $80000000, $FFFFFFFF, $FFFFFFFE, $FFFF);
var
  I, At, Count: Integer;
  Value: RawByteString;
begin
  Result := Data;
  UniqueString(Result);
  for I := 0 to Random(4) do
  begin
    if Result = '' then Exit;
    At := 1 + Random(Length(Result));
    { Most of what a file says about itself is at its two ends. }
    if Random(3) = 0 then
      At := 1 + Random(Min(64, Length(Result)))
    else if Random(3) = 0 then
      At := Length(Result) - Random(Min(64, Length(Result)));
    Count := 1 + Random(40);
    case Random(8) of
      0..2: Result[At] := AnsiChar(Random(256));
      3: Result[At] := AnsiChar(Ord(Result[At]) xor (1 shl Random(8)));
      4, 5:
        begin
          Value := Little(Sizes[Random(Length(Sizes))], 4);
          for Count := 1 to 4 do
            if At + Count - 1 <= Length(Result) then
              Result[At + Count - 1] := Value[Count];
        end;
      6: Delete(Result, At, Count);
      7: Insert(Copy(Result, At, Count), Result, 1 + Random(Length(Result)));
    end;
  end;
  if (Copy(Data, 2, 3) = 'PNG') and (Random(4) > 0) then
    MendPng(Result);
end;

{ UploadChecks looks at ranges and at numbers that do not fit, so a wrong index is an exception
  here. MISIHI_FUZZ is the number of damaged files of each kind. Others come each time then. }
procedure TUploadChecksTest.TestEveryCutIsNoCrash;
var
  Files: TArray<RawByteString>;
  Data, Other: RawByteString;
  I, Rounds, Kind, Seed: Integer;
begin
  Rounds := StrToIntDef(GetEnvironmentVariable('MISIHI_FUZZ'), 0);
  Seed := 1;
  if Rounds > 0 then
    Seed := GetTickCount64 and $FFFFFF
  else
    Rounds := 2000;
  RandSeed := Seed;
  Files := TArray<RawByteString>.Create(MakePicture('png'), MakePicture('jpg'), MakePicture('bmp'), Gif,
    'RIFF'#22#0#0#0'WEBPVP8L'#10#0#0#0'/'#9#$40#1#0'12345', MakeObjects('4 0 <</Type /Page>>'),
    MakePdf('3 0 obj <</A /B#43 /C>> endobj'),
    MakeXlsx('xl/_rels/a.rels', Format(Rels, ['hyperlink', 'External'])), MakeWideZip,
    MakeOle(['FileHeader', 'BodyText'], HwpHead(1)), Big(16) + 'ftypisom'#0#0#0#0 + Big(8) + 'moov',
    '<svg a="&#x41;"><g fill="url(#a)"/><use href="#a"/></svg>', '이름,값'#13#10#$C0#$CC);
  for Kind := 0 to High(Files) do
  begin
    Data := Files[Kind];
    for I := 0 to Length(Data) do
      Check(With_('*', '', 'a.csv', Copy(Data, 1, I)) <> '');
    for I := 1 to Rounds do
    begin
      Other := Damaged(Data);
      try
        Check(With_('*', '', 'a.csv', Other) <> '');
      except
        on E: Exception do
          Fail(Format('File %d, round %d, seed %d: %s: %s', [Kind, I, Seed, E.ClassName, E.Message]));
      end;
    end;
  end;
end;

procedure TUploadChecksTest.TestProgress;
begin
  Told := -1;
  ToldOnlyMore := True;
  CheckUpload('a.txt', StringOfChar('a', 1000000), @Tell);
  CheckEquals(100, Told);
  Check(ToldOnlyMore);
end;

initialization
  RegisterTest(TUploadChecksTest.Suite);
end.
