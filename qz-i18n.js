/* Shared UI localization. Never apply to question/answer content. */
(function(){
 'use strict';
 const KEY='qz_ui_language_v1';
 const valid=v=>v==='ar'||v==='en';
 function getLanguage(){try{const v=localStorage.getItem(KEY);if(valid(v))return v;}catch{}return document.documentElement.dataset.defaultLang==='ar'?'ar':'en';}
 function apply(lang){
  if(!valid(lang))return;
  document.documentElement.lang=lang;
  document.documentElement.dir=lang==='ar'?'rtl':'ltr';
  document.querySelectorAll('[data-i18n-ar][data-i18n-en]').forEach(node=>{node.textContent=lang==='ar'?node.dataset.i18nAr:node.dataset.i18nEn;});
  document.querySelectorAll('[data-i18n-aria-ar][data-i18n-aria-en]').forEach(node=>node.setAttribute('aria-label',lang==='ar'?node.dataset.i18nAriaAr:node.dataset.i18nAriaEn));
  document.querySelectorAll('[data-i18n-placeholder-ar][data-i18n-placeholder-en]').forEach(node=>node.setAttribute('placeholder',lang==='ar'?node.dataset.i18nPlaceholderAr:node.dataset.i18nPlaceholderEn));
  const root=document.documentElement;
  if(root.dataset.titleAr&&root.dataset.titleEn)document.title=lang==='ar'?root.dataset.titleAr:root.dataset.titleEn;
  document.querySelectorAll('[data-qz-lang]').forEach(node=>node.setAttribute('aria-pressed',String(node.dataset.qzLang===lang)));
 }
 function setLanguage(lang){if(!valid(lang))return;try{localStorage.setItem(KEY,lang);}catch{}apply(lang);document.dispatchEvent(new CustomEvent('qz:languagechange',{detail:{language:lang}}));}
 function init(){apply(getLanguage());document.querySelectorAll('[data-qz-lang]').forEach(node=>node.addEventListener('click',()=>setLanguage(node.dataset.qzLang)));}
 window.QzI18n=Object.freeze({getLanguage,setLanguage,apply});
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();