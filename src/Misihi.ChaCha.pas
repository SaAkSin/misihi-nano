{ The block function of ChaCha20 (RFC 8439). The kernel of a module makes its random numbers with
  it. It has a unit of its own so that the tests can check it.

  The kernel runs before the run time library, so nothing here may use that. }
unit Misihi.ChaCha;

{$mode objfpc}{$R-}{$Q-}{$S-}

interface

type
  TChaChaKey = array[0..7] of LongWord;
  TChaChaNonce = array[0..2] of LongWord;
  TChaChaBlock = array[0..15] of LongWord;

procedure ChaChaBlock(const Key: TChaChaKey; Counter: LongWord; const Nonce: TChaChaNonce;
  out Block: TChaChaBlock);

implementation

procedure ChaChaBlock(const Key: TChaChaKey; Counter: LongWord; const Nonce: TChaChaNonce;
  out Block: TChaChaBlock);
var
  Start: TChaChaBlock;
  I: LongInt;

  procedure Quarter(A, B, C, D: LongInt);
  begin
    Block[A] := LongWord(Block[A] + Block[B]);
    Block[D] := RolDWord(Block[D] xor Block[A], 16);
    Block[C] := LongWord(Block[C] + Block[D]);
    Block[B] := RolDWord(Block[B] xor Block[C], 12);
    Block[A] := LongWord(Block[A] + Block[B]);
    Block[D] := RolDWord(Block[D] xor Block[A], 8);
    Block[C] := LongWord(Block[C] + Block[D]);
    Block[B] := RolDWord(Block[B] xor Block[C], 7);
  end;

begin
  Start[0] := $61707865;
  Start[1] := $3320646E;
  Start[2] := $79622D32;
  Start[3] := $6B206574;
  for I := 0 to 7 do Start[4 + I] := Key[I];
  Start[12] := Counter;
  for I := 0 to 2 do Start[13 + I] := Nonce[I];
  for I := 0 to 15 do Block[I] := Start[I];
  for I := 1 to 10 do
  begin
    Quarter(0, 4, 8, 12);
    Quarter(1, 5, 9, 13);
    Quarter(2, 6, 10, 14);
    Quarter(3, 7, 11, 15);
    Quarter(0, 5, 10, 15);
    Quarter(1, 6, 11, 12);
    Quarter(2, 7, 8, 13);
    Quarter(3, 4, 9, 14);
  end;
  for I := 0 to 15 do
  begin
    Block[I] := LongWord(Block[I] + Start[I]);
    { It has the key. }
    Start[I] := 0;
  end;
end;

end.
