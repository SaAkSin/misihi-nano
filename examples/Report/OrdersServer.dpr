{ The same for applications on other computers: instead of MisihiServe, with the callbacks of this
  computer. The database is only here. Settings: see Misihi.Serve }
program OrdersServer;

{$APPTYPE CONSOLE}

uses
  cthreads, Misihi.Serve, OrdersHostServe, OrdersDb;

begin
  ProvideOrders(TOrdersDb.Create('orders.sqlite'));
  ServeModules;
end.
