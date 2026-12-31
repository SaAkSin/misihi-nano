program MisihiNanoTests;

{$APPTYPE CONSOLE}

uses
  {$ifdef UNIX}cthreads,{$endif}
  TextTestRunner,
  ImageTest in 'Unit/ImageTest.pas',
  SettingsTest in 'Unit/SettingsTest.pas',
  MachineTest in 'Feature/MachineTest.pas',
  PoolTest in 'Feature/PoolTest.pas',
  ModulesTest in 'Feature/ModulesTest.pas';

begin
  TextTestRunner.RunRegisteredTests(rxbHaltOnFailures).Free;
end.
