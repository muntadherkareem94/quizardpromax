// Shared transport. Separate service-only gates choose and lock the recipient.
const graph="https://graph.facebook.com/v26.0";
const app="1415501157117352";
export function pilotRpc(base,role) {
  return async (name,args)=>{
    const r=await fetch(base+"/rest/v1/rpc/"+name,{
      method:"POST",headers:{apikey:role,Authorization:"Bearer "+role,"Content-Type":"application/json"},
      body:JSON.stringify(args),signal:AbortSignal.timeout(8000)
    });
    if(!r.ok)throw Error("pilot_rpc_"+r.status);
    return r.json();
  };
}

async function tokenForPage(page){
  const token=Deno.env.get("QZ_META_PAGE_ACCESS_TOKEN")?.trim();
  const secret=Deno.env.get("QZ_META_APP_SECRET")?.trim();
  if(!token||!secret)return null;
  const url=new URL(graph+"/debug_token");
  url.searchParams.set("input_token",token);
  url.searchParams.set("access_token",app+"|"+secret);
  const r=await fetch(url,{signal:AbortSignal.timeout(8000)});
  const payload=await r.json().catch(()=>({}));
  const d=payload?.data;
  if(!r.ok||d?.is_valid!==true){
    const err=payload?.error??d?.error;
    console.warn("QZ_PAGE_ACCESS_DENIED",r.status,Number(err?.code)||0,Number(err?.error_subcode)||0);
    return null;
  }
  const perm=d?.granular_scopes?.find?.(s=>s.scope==="pages_messaging");
  if(!r.ok||d?.is_valid!==true||d.type!=="PAGE"||String(d.app_id)!==app||String(d.profile_id)!==page
    ||!Array.isArray(d.scopes)||!d.scopes.includes("pages_messaging")
    ||(Array.isArray(perm?.target_ids)&&!perm.target_ids.map(String).includes(page)))return null;
  return token;
}

export async function deliverPilot(rpc,page,mid,liveDraft=null){
  const token=await tokenForPage(page);
  if(!token)return "PAGE_NOT_VERIFIED";
  const gate=(action,id)=>liveDraft?rpc("qz_agent_live_gate",{p_action:action,p_mid:mid,p_id:id??null,
    ...(action==="reserve"?{p_reply:liveDraft.reply,p_rule:liveDraft.rule_key}:{})}):rpc("qz_agent_pilot_gate",{p_action:action,p_mid:mid,p_id:id??null});
  const claim=await gate("reserve");
  if(claim?.code!=="RESERVED"||!claim.id)return "NO_RESERVATION";
  const finish=async(status,msgId=null,err=null)=>{
    const res=await rpc("qz_agent_finish_send",{p_id:claim.id,p_status:status,p_meta_message_id:msgId,p_meta_code:err});
    return res?.code==="RECORDED"&&res.status===status?status:"CHECK_OUTBOX";
  };
  const ready=await gate("preflight",claim.id).catch(()=>null);
  if(ready?.code!=="READY"||!/^\d{1,40}$/.test(ready.sender)||typeof ready.body!=="string"||
    !ready.body.trim()||ready.body.length>2000)return finish("rejected");
  let res,data;
  try{
    res=await fetch(graph+"/"+page+"/messages",{
      method:"POST",headers:{Authorization:"Bearer "+token,"Content-Type":"application/json"},
      body:JSON.stringify({recipient:{id:ready.sender},messaging_type:"RESPONSE",message:{text:ready.body}}),
      signal:AbortSignal.timeout(12000)
    });
    data=await res.json().catch(()=>({}));
  }catch{return finish("unknown");}
  if(res.ok&&typeof data?.message_id==="string"&&data.message_id.length>0&&data.message_id.length<=500
     &&String(data.recipient_id)===ready.sender)return finish("sent",data.message_id);
  const code=Number.isInteger(data?.error?.code)?data.error.code:null;
  return finish(res.status>=400&&res.status<500&&code!==null?"rejected":"unknown",null,code);
}

export async function processShadow(base,role,page,mids,semantic){
  const rpc=pilotRpc(base,role);
  for(const mid of mids.slice(0,5)){
    try{
      const gate=await rpc("qz_agent_pilot_gate",{p_action:"check",p_mid:mid}).catch(()=>null);
      const open=gate?.code==="OPEN"&&gate.anchor===false;
      const proposal=await semantic(base,role,page,[mid],open);
      if(open&&proposal?.ready===true){
        const result=await deliverPilot(rpc,page,mid);
        console.log("QZ_TEST_DELIVERY",result);
      }else if(open){
        console.warn("QZ_TEST_NO_DRAFT",proposal?.code??"INELIGIBLE");
      }
    }catch{console.warn("QZ_TEST_DELIVERY_CHECK");}
  }
}
