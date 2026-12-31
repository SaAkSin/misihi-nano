program MisihiNanoTests;

{$APPTYPE CONSOLE}

uses
  {$ifdef UNIX}cthreads,{$endif}
  TextTestRunner,
  ImageTest in 'Unit/ImageTest.pas',
  Misihi.ChaCha in '../src/Misihi.ChaCha.pas',
  ChaChaTest in 'Unit/ChaChaTest.pas',
  TlsTest in 'Unit/TlsTest.pas',
  DataTest in 'Unit/DataTest.pas',
  StubsTest in 'Unit/StubsTest.pas',
  SettingsTest in 'Unit/SettingsTest.pas',
  UploadChecksTest in 'Unit/UploadChecksTest.pas',
  MachineTest in 'Feature/MachineTest.pas',
  PoolTest in 'Feature/PoolTest.pas',
  ModulesTest in 'Feature/ModulesTest.pas',
  UploadTest in 'Feature/UploadTest.pas',
  RemoteTest in 'Feature/RemoteTest.pas',
  StubTest in 'Feature/StubTest.pas',
  CallbackTest in 'Feature/CallbackTest.pas';

begin
  TextTestRunner.RunRegisteredTests(rxbHaltOnFailures).Free;
end.
