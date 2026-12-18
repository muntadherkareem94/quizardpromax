// Approved FAQ memory. No embeddings, no model calls, no implicit learning.
export const MEMORY_INTENTS=new Set(['unknown','greeting','signup']);
export const normalizeQuestion=s=>String(s||'').normalize('NFKC').toLowerCase().replace(/[\u064B-\u065F\u0670\u0640]/g,'').replace(/[أإآ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').replace(/[^\p{L}\p{N}]+/gu,' ').replace(/\s+/g,' ').trim();
const contact=/[\p{N}@]|https?:|www\.|(?:\b[a-z0-9-]+\.(?:com|net|org|io|me|iq|co)\b)/iu;
const financial=/(?:سعر|اسعار|أسعار|خصم|تخفيض|دينار|د\.\s*ع|دولار|\biqd\b|\busd\b|\bprice\b|\bdiscount\b|\bcoupon\b|\brefund\b|استرجاع|تعويض|ضمان نجاح|نجاح مضمون|تحويل بنكي|رقم البطاق|رمز التحقق|password|\botp\b|\biban\b|كلمه المرور|كلمة المرور|باسورد)/iu;
// Pricing, access, account-specific and consequential cases must stay live/human-reviewed.
export function isMemorySafe(text){return typeof text==='string'&&text.trim().length>=3&&!contact.test(text)&&!financial.test(text);}
export function canUseMemory(message,intent){return MEMORY_INTENTS.has(intent)&&isMemorySafe(message);}
export function validateMemory(input){
 if(!input||typeof input.question!=='string'||typeof input.answer!=='string'||!Array.isArray(input.aliases)||input.aliases.length>6)return {ok:false,code:'MEMORY_INVALID'};
 const question=input.question.trim(),answer=input.answer.trim(),aliases=input.aliases.map(x=>typeof x==='string'?x.trim():'');
 if(question.length>240||answer.length>1200||aliases.some(x=>x.length>240)||[question,answer,...aliases].some(x=>!isMemorySafe(x)))return {ok:false,code:'MEMORY_UNSAFE'};
 const keys=[question,...aliases].map(normalizeQuestion);
 if(keys.some(x=>x.length<3||x.length>240)||new Set(keys).size!==keys.length)return {ok:false,code:'MEMORY_DUPLICATE_VARIANT'};
 return {ok:true,question,answer,aliases,keys};
}
export function findApprovedMemory(message,entries,intent,speciality){
 if(!canUseMemory(message,intent)||!Array.isArray(entries))return null;
 const normalized=normalizeQuestion(message);
 // Only a marked last question or an entire question is eligible for an exact approved alias match.
 const last=String(message).match(/(?:آخر|اخر)\s+(?:سؤال|سوال|طلب)\s*[:：]\s*([^\n]+)\s*$/u);
 const key=last?normalizeQuestion(last[1]):normalized;
 const hits=entries.filter(e=>e.enabled===true&&(e.scope==='*'||e.scope===speciality)&&Array.isArray(e.match_keys)&&e.match_keys.includes(key)&&isMemorySafe(e.answer));
 // Conflicting records do not produce a reply.
 if(hits.length!==1)return null;
 return {intent:'approved_memory',text:hits[0].answer,review:true,facts:[],memoryId:hits[0].id,question:hits[0].question};
}
