// Keep current application logic online; allow offline fallback for study pages.
const CACHE_NAME = 'quizard-app-shell-v25';
const STUDY_PAGES = new Set(['/dashboard.html','/book_chapters.html','/disciplines_chapters.html','/quiz_page.html','/performance_analytics.html']);
const APP_SHELL = [...STUDY_PAGES,'/main-styles.css','/tailwind.css','/supabaseClient.js','/qz-suspended-catalog.js?v=2','/manifest.json','/images/logo.png','/images/icons/icon-192x192.png','/images/icons/icon-512x512.png'];
self.addEventListener('install', event => {
  event.waitUntil((async () => {
    const cache=await caches.open(CACHE_NAME);
    await Promise.allSettled(APP_SHELL.map(path=>cache.add(new Request(path,{cache:'reload'}))));
    await self.skipWaiting();
  })());
});
self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    const names=await caches.keys();
    await Promise.all(names.filter(name=>name.startsWith('quizard-app-shell-')&&name!==CACHE_NAME).map(name=>caches.delete(name)));
    await self.clients.claim();
  })());
});
async function save(cache,request,response){
  if(response.ok&&response.type==='basic'&&!response.redirected&&!/no-store/i.test(response.headers.get('Cache-Control')||'')){
    try{await cache.put(request,response.clone());}catch{}
  }
}
async function currentOrCached(request,key){
  const cache=await caches.open(CACHE_NAME);
  try{
    const response=await fetch(request,{cache:'no-cache'});
    await save(cache,key,response);
    return response;
  }catch(error){
    const cached=await cache.match(key);
    if(cached)return cached;
    throw error;
  }
}
self.addEventListener('fetch',event=>{
  const request=event.request;
  const url=new URL(request.url);
  // Never cache provider/API requests, authenticated responses, or payment/auth URL parameters.
  if(url.origin!==self.location.origin||request.method!=='GET'||request.headers.has('authorization'))return;
  const html=request.mode==='navigate'||(request.headers.get('accept')||'').includes('text/html');
  if(html){
    const canonical=url.pathname.endsWith('.html')?url.pathname:url.pathname+'.html';
    if(STUDY_PAGES.has(canonical)&&![...url.searchParams.keys()].some(k=>/token|code|payment|session|secret/i.test(k))){
      event.respondWith(currentOrCached(request,new Request(new URL(canonical,self.location.origin))));
    }else{
      event.respondWith(fetch(request,{cache:'no-store'}));
    }
    return;
  }
  if(url.search&&url.pathname!=='/qz-suspended-catalog.js')return;
  if(/\.(css|js|json)$/i.test(url.pathname)){
    event.respondWith(currentOrCached(request,request));
    return;
  }
  if(url.pathname.startsWith('/images/')&&/\.(png|jpe?g|svg|webp|gif|ico)$/i.test(url.pathname)){
    const update=(async()=>{
      const cache=await caches.open(CACHE_NAME);
      try{const response=await fetch(request);await save(cache,request,response);return response;}catch{return null;}
    })();
    event.waitUntil(update.then(()=>{}));
    event.respondWith((async()=>{
      const cached=await (await caches.open(CACHE_NAME)).match(request);
      return cached||(await update)||Response.error();
    })());
  }
});
self.addEventListener('message',event=>{
  if(event.data?.type==='SKIP_WAITING')self.skipWaiting();
});
