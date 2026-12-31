program MisihiNanoTests;

{$APPTYPE CONSOLE}

uses
  TextTestRunner,
  ImageTest in 'Unit/ImageTest.pas',
  MachineTest in 'Feature/MachineTest.pas';

begin
  TextTestRunner.RunRegisteredTests(rxbHaltOnFailures).Free;
end.
