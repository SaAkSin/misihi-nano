{ A module of misihi-nano: makes small pictures out of uploaded ones. }
program Picture;

{$mode objfpc}{$H+}

uses
  Misihi.Module, SysUtils, Classes, fpjson, jsonparser,
  FPImage, FPReadJPEG, FPReadPNG, FPWriteJPEG;

{ Data: the longest side as 2 bytes, then the picture. The answer is a JPEG. }
function Thumbnail(const Data: RawByteString): RawByteString;
var
  Source: TStringStream;
  Big, Small: TFPMemoryImage;
  Reader: TFPCustomImageReader;
  Writer: TFPWriterJPEG;
  Side, W, H, X, Y, I, J, X0, X1, Y0, Y1: Integer;
  R, G, B, N: Int64;
  C: TFPColor;
begin
  Side := Ord(Data[1]) + Ord(Data[2]) shl 8;
  Big := TFPMemoryImage.Create(0, 0);
  Small := nil;
  Reader := nil;
  Source := TStringStream.Create(Copy(Data, 3, MaxInt));
  try
    if Copy(Data, 3, 2) = #$FF#$D8 then Reader := TFPReaderJPEG.Create
    else Reader := TFPReaderPNG.Create;
    Big.LoadFromStream(Source, Reader);
    if Big.Width > Big.Height then
    begin
      W := Side; H := Big.Height * Side div Big.Width;
    end
    else
    begin
      H := Side; W := Big.Width * Side div Big.Height;
    end;
    if W < 1 then W := 1;
    if H < 1 then H := 1;
    Small := TFPMemoryImage.Create(W, H);
    for Y := 0 to H - 1 do
      for X := 0 to W - 1 do
      begin
        X0 := X * Big.Width div W; X1 := (X + 1) * Big.Width div W - 1;
        Y0 := Y * Big.Height div H; Y1 := (Y + 1) * Big.Height div H - 1;
        if X1 < X0 then X1 := X0;
        if Y1 < Y0 then Y1 := Y0;
        R := 0; G := 0; B := 0;
        N := (X1 - X0 + 1) * (Y1 - Y0 + 1);
        for J := Y0 to Y1 do
          for I := X0 to X1 do
          begin
            C := Big.Colors[I, J];
            Inc(R, C.Red); Inc(G, C.Green); Inc(B, C.Blue);
          end;
        Small.Colors[X, Y] := FPColor(R div N, G div N, B div N);
      end;
    Source.Free;
    Source := TStringStream.Create('');
    Writer := TFPWriterJPEG.Create;
    try
      Writer.CompressionQuality := 85;
      Small.SaveToStream(Source, Writer);
    finally
      Writer.Free;
    end;
    Result := Source.DataString;
  finally
    Source.Free; Reader.Free; Small.Free; Big.Free;
  end;
end;

{ Shows that Classes, exceptions, JSON, floats and the clock work. }
function About(const Data: RawByteString): RawByteString;
var
  O: TJSONObject;
  L: TStringList;
begin
  L := TStringList.Create;
  O := TJSONObject.Create;
  try
    L.CommaText := 'unikernel,misihi,pascal';
    L.Sort;
    O.Add('words', L.CommaText);
    O.Add('time', FormatDateTime('yyyy-mm-dd hh:nn:ss', Now));
    O.Add('heap', Int64(GetHeapStatus.TotalAllocated));
    O.Add('root', Sqrt(2.0));
    O.Add('cpu', {$I %FPCTARGETCPU%});
    Result := O.AsJSON;
  finally
    O.Free; L.Free;
  end;
end;

function Echo(const Data: RawByteString): RawByteString;
begin
  Result := Data;
end;

function Fail(const Data: RawByteString): RawByteString;
begin
  raise EConvertError.Create('The module says no.');
end;

function WriteNil(const Data: RawByteString): RawByteString;
var
  P: PInteger;
begin
  P := nil;
  P^ := 1;
  Result := 'written';
end;

function WriteCode(const Data: RawByteString): RawByteString;
begin
  PByte(@Echo)^ := 0;
  Result := 'written';
end;

function Deep(N: Integer): Integer;
var
  Room: array[0..255] of Integer;
begin
  Room[N and 255] := N;
  Result := Deep(N + 1) + Room[N and 255];
end;

function Overflow(const Data: RawByteString): RawByteString;
begin
  Result := IntToStr(Deep(0));
end;

function Hang(const Data: RawByteString): RawByteString;
begin
  while True do ;
end;

begin
  Provide('thumbnail', @Thumbnail);
  Provide('about', @About);
  Provide('echo', @Echo);
  Provide('fail', @Fail);
  Provide('nil', @WriteNil);
  Provide('code', @WriteCode);
  Provide('overflow', @Overflow);
  Provide('hang', @Hang);
  Serve;
end.
