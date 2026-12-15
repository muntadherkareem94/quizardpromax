// Retired sandbox endpoint. Do not create payments, write entitlements or contact providers.
Deno.serve((_req: Request) => new Response(JSON.stringify({error:'Sandbox payment endpoint retired'}),{status:410,headers:{'Content-Type':'application/json','Cache-Control':'no-store'}}));
