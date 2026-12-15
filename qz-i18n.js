/* Shared UI localization. Never apply to question/answer content. */
(function(){
 'use strict';
 const KEY='qz_ui_language_v1';
 const valid=v=>v==='ar'||v==='en';
 let activeLanguage=null;
 function getLanguage(){if(activeLanguage)return activeLanguage;try{const v=localStorage.getItem(KEY);if(valid(v))return v;}catch{}return document.documentElement.dataset.defaultLang==='ar'?'ar':'en';}
 function apply(lang){
  if(!valid(lang))return;
  activeLanguage=lang;
  document.documentElement.lang=lang;
  document.documentElement.dir=lang==='ar'?'rtl':'ltr';
  document.querySelectorAll('[data-i18n-ar][data-i18n-en]').forEach(node=>{node.textContent=lang==='ar'?node.dataset.i18nAr:node.dataset.i18nEn;});
  document.querySelectorAll('[data-i18n-aria-ar][data-i18n-aria-en]').forEach(node=>node.setAttribute('aria-label',lang==='ar'?node.dataset.i18nAriaAr:node.dataset.i18nAriaEn));
  document.querySelectorAll('[data-i18n-placeholder-ar][data-i18n-placeholder-en]').forEach(node=>node.setAttribute('placeholder',lang==='ar'?node.dataset.i18nPlaceholderAr:node.dataset.i18nPlaceholderEn));
  document.querySelectorAll('[data-i18n-label-ar][data-i18n-label-en]').forEach(node=>node.setAttribute('label',lang==='ar'?node.dataset.i18nLabelAr:node.dataset.i18nLabelEn));
  document.querySelectorAll('[data-i18n-title-ar][data-i18n-title-en]').forEach(node=>node.setAttribute('title',lang==='ar'?node.dataset.i18nTitleAr:node.dataset.i18nTitleEn));
  const root=document.documentElement;
  if(root.dataset.titleAr&&root.dataset.titleEn)document.title=lang==='ar'?root.dataset.titleAr:root.dataset.titleEn;
  document.querySelectorAll('[data-qz-lang]').forEach(node=>node.setAttribute('aria-pressed',String(node.dataset.qzLang===lang)));
  document.querySelectorAll('[data-qz-language-select]').forEach(node=>{node.value=lang;});
  document.querySelectorAll('[data-qz-language-toggle]').forEach(node=>{node.setAttribute('data-current-lang',lang);node.setAttribute('aria-pressed',String(lang==='ar'));node.setAttribute('title',lang==='ar'?'Switch to English':'التبديل إلى العربية');});
 }
 function setLanguage(lang){if(!valid(lang))return;try{localStorage.setItem(KEY,lang);}catch{}apply(lang);document.dispatchEvent(new CustomEvent('qz:languagechange',{detail:{language:lang}}));}
 function init(){apply(getLanguage());document.querySelectorAll('[data-qz-lang]').forEach(node=>node.addEventListener('click',()=>setLanguage(node.dataset.qzLang)));document.querySelectorAll('[data-qz-language-select]').forEach(node=>node.addEventListener('change',()=>setLanguage(node.value)));document.querySelectorAll('[data-qz-language-toggle]').forEach(node=>node.addEventListener('click',()=>setLanguage(getLanguage()==='ar'?'en':'ar')));}
 function watchDynamic(root){if(!root||typeof MutationObserver==='undefined')return;const selector='[data-i18n-ar][data-i18n-en]';const update=node=>{if(node.nodeType!==1)return;const localize=el=>{const value=getLanguage()==='ar'?el.dataset.i18nAr:el.dataset.i18nEn;if(el.textContent!==value)el.textContent=value;};if(node.matches(selector))localize(node);node.querySelectorAll(selector).forEach(localize);};const observer=new MutationObserver(records=>records.forEach(record=>record.addedNodes.forEach(update)));observer.observe(root,{childList:true,subtree:true});return observer;}
 function setText(node,ar,en){if(!node)return;node.dataset.i18nAr=String(ar);node.dataset.i18nEn=String(en);node.textContent=getLanguage()==='ar'?ar:en;}
 window.QzI18n=Object.freeze({getLanguage,setLanguage,apply,setText,watchDynamic});
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();