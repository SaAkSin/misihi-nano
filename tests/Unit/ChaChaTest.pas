unit ChaChaTest;

interface

uses
  SysUtils, TestFramework, Misihi.ChaCha;

type
  TChaChaTest = class(TTestCase)
  published
    procedure TestBlockOfTheStandard;
  end;

implementation

{ RFC 8439, 2.3.2 }
procedure TChaChaTest.TestBlockOfTheStandard;
const
  Nonce: TChaChaNonce = ($09000000, $4A000000, 0);
  Expected: TChaChaBlock = ($E4E7F110, $15593BD1, $1FDD0F50, $C47120A3, $C7F4D1C7, $0368C033,
    $9AAA2204, $4E6CD4C3, $466482D2, $09AA9F07, $05D7C214, $A2028BD9, $D19C12B5, $B94E16DE,
    $E883D0CB, $4E3C50A2);
var
  Key: TChaChaKey;
  Block: TChaChaBlock;
  I: Integer;
begin
  for I := 0 to 31 do
    PByte(@Key)[I] := I;
  ChaChaBlock(Key, 1, Nonce, Block);
  for I := 0 to High(Block) do
    CheckEquals(IntToHex(Expected[I], 8), IntToHex(Block[I], 8), IntToStr(I));
end;

initialization
  RegisterTest(TChaChaTest.Suite);
end.
