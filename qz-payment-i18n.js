/* Presentation-only helpers for store and payment UI. */
export function language(){try{return window.QzI18n?.getLanguage() || (localStorage.getItem('qz_ui_language_v1')==='ar'?'ar':'en');}catch{return 'en';}}
export const tr=(en,ar)=>language()==='ar'?ar:en;
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
export function label(en,ar){return '<span data-i18n-en="'+esc(en)+'" data-i18n-ar="'+esc(ar)+'">'+esc(tr(en,ar))+'</span>';}
export function setLabel(node,en,ar){if(!node)return;node.dataset.i18nEn=String(en);node.dataset.i18nAr=String(ar);node.textContent=tr(en,ar);}
export function readLabel(node){const source=node?.dataset.i18nEn!==undefined?node:node?.querySelector('[data-i18n-en][data-i18n-ar]');return [source?.dataset.i18nEn??node?.textContent??'',source?.dataset.i18nAr??node?.textContent??''];}
export const monthsLabel=n=>label(n+' months',n+' أشهر');
export const money=n=>Number(n).toLocaleString('en-IQ')+' IQD';
