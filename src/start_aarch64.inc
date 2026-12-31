{ The device tree }
function Big32(P: PByte): LongWord;
begin
  Big32 := LongWord(P[0]) shl 24 or LongWord(P[1]) shl 16 or LongWord(P[2]) shl 8 or P[3];
end;

function Same(P, Name: PChar; Whole: Boolean): Boolean;
begin
  while (Name^ <> #0) and (P^ = Name^) do begin Inc(P); Inc(Name); end;
  Same := (Name^ = #0) and (not Whole or (P^ = #0));
end;

procedure ReadMachine(Info: QWord);
var
  P, Names: PByte;
  Token, Size, I: LongWord;
  Memory: Boolean;
begin
  if Big32(PByte(Info)) <> $D00DFEED then Die('no device tree', Info);
  P := PByte(Info + Big32(PByte(Info + 8)));
  Names := PByte(Info + Big32(PByte(Info + 12)));
  Memory := False;
  repeat
    Token := Big32(P);
    Inc(P, 4);
    if Token = 1 then
    begin
      Memory := Same(PChar(P), 'memory@', False);
      while P^ <> 0 do Inc(P);
      P := PByte((PtrUInt(P) + 4) and not QWord(3));
    end
    else if Token = 3 then
    begin
      Size := Big32(P);
      if Memory and Same(PChar(Names + Big32(P + 4)), 'reg', True) then
        RamPages := (QWord(Big32(P + 16)) shl 32 + Big32(P + 20)) div PageSize;
      if Same(PChar(Names + Big32(P + 4)), 'bootargs', True) then CmdLine := PChar(P + 8);
      P := PByte((PtrUInt(P) + 8 + Size + 3) and not QWord(3));
    end;
  until (Token = 9) or (Token = 0);
  HeapPage := (PhysOf(PtrUInt(@ImageEnd)) - RamBase + PageSize - 1) div PageSize;
  TickHz := TickRate;
  for I := 0 to 31 do
    if (Get32($0A000000 + I * $200) = $74726976) and (Get32($0A000000 + I * $200 + RegDevice) = 3) then
    begin
      Dev := $0A000000 + I * $200;
      DevIrq := 48 + I;
    end;
end;
