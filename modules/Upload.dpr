{ A module of misihi-nano: looks at files that visitors have uploaded, before anybody else
  does. UploadChecks says what it looks for. }
program Upload;

{$mode objfpc}{$H+}
{ What comes from outside must not reach other memory. }
{$R+}{$Q+}

uses
  Misihi.Module, SysUtils, UploadChecks;

{ Data: the size of the name as 2 bytes, the name in UTF-8, then the file. The answer is JSON. }
function Inspect(const Data: RawByteString): RawByteString;
var
  Size: Integer;
begin
  if Length(Data) < 2 then
    raise EConvertError.Create('There is no name and no file.');
  Size := Ord(Data[1]) + Ord(Data[2]) shl 8;
  if Size + 2 > Length(Data) then
    raise EConvertError.Create('The name is not complete.');
  Result := CheckUpload(Copy(Data, 3, Size), Copy(Data, 3 + Size, MaxInt), @Report);
end;

type
  TSource = class
    procedure Read(Offset: Int64; out Buffer; Count: Integer);
  end;

procedure TSource.Read(Offset: Int64; out Buffer; Count: Integer);
begin
  ReadSource(Offset, Buffer, Count);
end;

{ The file is the source of the call, so it can have any size. Data: the settings, see CheckFile }
function Check(const Data: RawByteString): RawByteString;
var
  Source: TSource;
begin
  if SourceSize < 0 then
    raise EConvertError.Create('There is no file.');
  Source := TSource.Create;
  try
    Result := CheckFile(Data, SourceSize, @Source.Read, @Report);
  finally
    Source.Free;
  end;
end;

begin
  Provide('check', @Check);
  Provide('inspect', @Inspect);
  Serve;
end.
