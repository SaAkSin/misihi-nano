{ PVH: struct hvm_start_info and its memory map }
procedure ReadMachine(Info: QWord);
var
  Map, I: QWord;
  P: PChar;
  Size, Addr: QWord;
begin
  if PD(Info)^ <> $336EC578 then Die('not started by PVH', PD(Info)^);
  CmdLine := PChar(PQ(Info + 24)^);
  Map := PQ(Info + 40)^;
  if (PD(Info + 4)^ < 1) or (Map = 0) then Die('no memory map', 0);
  for I := 1 to PD(Info + 48)^ do
  begin
    if (PD(Map + 16)^ = 1) and (PQ(Map)^ = $100000) then
      RamPages := (PQ(Map)^ + PQ(Map + 8)^) div PageSize;
    Inc(Map, 24);
  end;
  HeapPage := (PtrUInt(@ImageEnd) + PageSize - 1) div PageSize;
  { QEMU has a counter of 1 GHz without KVM. KVM will need its own clock here. }
  TickHz := 1000000000;
  { virtio_mmio.device=512@0xfeb00e00:12, once for each place }
  P := CmdLine;
  if P <> nil then
    while P^ <> #0 do
    begin
      if (P[0] = '@') and (P[1] = '0') and (P[2] = 'x') then
      begin
        Inc(P, 3);
        Addr := 0;
        while P^ in ['0'..'9', 'a'..'f'] do
        begin
          if P^ <= '9' then Addr := Addr shl 4 + Ord(P^) - 48
          else Addr := Addr shl 4 + Ord(P^) - 87;
          Inc(P);
        end;
        Size := 0;
        if P^ = ':' then Inc(P);
        while P^ in ['0'..'9'] do
        begin
          Size := Size * 10 + Ord(P^) - 48;
          Inc(P);
        end;
        if (Get32(Addr) = $74726976) and (Get32(Addr + RegDevice) = 3) then
        begin
          Dev := Addr;
          DevIrq := Size;
        end;
      end
      else Inc(P);
    end;
end;
