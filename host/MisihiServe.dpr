{ Runs modules for programs on other computers. Arti Studio puts it on a server when the
  deployment diagram lets a program on another one call its modules. Misihi.Serve describes the
  settings, and how a program of your own does the same with callbacks. }
program MisihiServe;

{$APPTYPE CONSOLE}

uses
  cthreads, Misihi.Serve;

begin
  ServeModules;
end.
