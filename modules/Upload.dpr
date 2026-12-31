{ A module of misihi-nano: looks at files that visitors have uploaded, before anybody else
  does. UploadChecks says what it looks for. }
program Upload;

{$mode objfpc}{$H+}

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

begin
  Provide('inspect', @Inspect);
  Serve;
end.
