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
    procedure TestEveryCutIsNoCrash;
    procedure TestProgress;
  end;

{ A picture of so many pixels, as BMP, GIF, JPEG or PNG }
function MakePicture(const Kind: string; Width: Integer = 40; Height: Integer = 30): RawByteString;

implementation

uses
  FPImage, FPWriteBMP, FPWriteJPEG, FPWritePNG, fpjson, jsonparser, paszlib;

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

procedure Tell(Percent: Integer);
begin
  ToldOnlyMore := ToldOnlyMore and (Percent >= Told) and (Percent <= 100);
  Told := Percent;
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
begin
  Bad('gif', 'GIF89a'#$FF#$FF#$FF#$FF#0#0#0';', rsTooLarge);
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
  Bad('a.svg', '<svg/>', rsUnsupported);
end;

procedure TUploadChecksTest.TestOthers;
begin
  Bad('a.txt', '', rsEmpty);
  Bad('a.exe', 'MZ'#0#1, rsUnsupported);
  Bad('a.jpg', '<script>alert(1)</script>', rsUnsupported);
end;

{ With checks for ranges on, a wrong index would be an exception. }
procedure TUploadChecksTest.TestEveryCutIsNoCrash;
var
  Data, Other: RawByteString;
  I, J: Integer;
begin
  RandSeed := 1;
  for Data in TArray<RawByteString>.Create(MakePicture('png'), MakePicture('jpg'), MakePicture('bmp'), Gif,
    'RIFF'#22#0#0#0'WEBPVP8L'#10#0#0#0'/'#9#$40#1#0'12345', MakeObjects('4 0 <</Type /Page>>'),
    MakeXlsx('xl/_rels/a.rels', Format(Rels, ['hyperlink', 'External']))) do
  begin
    for I := 0 to Length(Data) do
      Check(CheckUpload('a', Copy(Data, 1, I)) <> '');
    for I := 1 to 3000 do
    begin
      Other := Data;
      UniqueString(Other);
      for J := 0 to Random(4) do
        Other[1 + Random(Length(Other))] := AnsiChar(Random(256));
      Check(CheckUpload('a', Other) <> '');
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
