// Run with Node 24. No network, private data or API keys.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
const source = readFileSync(new URL('../functions/claude-proxy/index.ts',import.meta.url),'utf8').replace(/^import .*$/gm,'');
let handler, permitted=true, decision='ok', calls=0, reservations=0;
const db={
  from(t){assert.equal(t,'ios_devices');return this},select(){return this},
  eq(k,v){if(k==='claude_allowed') assert.equal(v,true);return this},
  maybeSingle(){return {data:permitted?{}:null}},
  rpc(n,p){assert.equal(n,'ios_reserve_claude');assert.equal(p.p_tokens,16000);assert.ok(p.p_bytes>0); reservations++;return {data:decision}}
};
class MockClaude {
  beta={messages:{stream(p){calls++;assert.equal(p.max_tokens,16000);return {finalMessage:async()=>({content:[{type:'text',text:'ok'}]})}}}};
}
const deno={env:{get:()=> 'test'},serve(f){handler=f}};
new Function('Deno','createClient','Anthropic',stripTypeScriptTypes(source))(deno,()=>db,MockClaude);
const payload={betas:['server-side-fallback-2026-07-01','thinking-binding-controls-2026-08-01'],request:{
  model:'claude-opus-5-5', max_tokens:16000, system:[{type:'text',text:'test'}],
  tools:[{name:'example',input_schema:{type:'object'}}],messages:[{role:'user',content:'測試'}],
  thinking:{type:'adaptive',block_binding:{prefix_mismatch_behavior:'drop_block'}},
  output_config:{effort:'high'},cache_control:{type:'ephemeral'},fallbacks:'default'
}};
async function check(status,body=payload,password='test'){
 const r=await handler(new Request('https://example.invalid/',{method:'POST',headers:{'x-store-password':password,'x-device-code':'test_device_123456789'},body:JSON.stringify(body)}));
 assert.equal(r.status,status);
 return r.json()
}
await check(401,payload,'wrong');
permitted=false;await check(401);permitted=true;
await check(400,{request:{...payload.request,max_tokens:16001}});
await check(400,{request:{...payload.request,tools:[{type:'web_search'}]}});
assert.equal((await check(400,{request:{...payload.request,model:'unsupported'}})).error.code,'model_not_allowed');
assert.equal((await check(400,{...payload,betas:['unsupported']})).error.code,'beta_not_allowed');
await check(400,null);
assert.equal(reservations,0);
for(const result of ['rate_limited','quota_exhausted']){decision=result;assert.equal((await check(429)).error.code,result)}
decision=null;await check(503);
assert.equal(calls,0);
decision='ok';assert.equal((await check(200)).content[0].text,'ok');
assert.equal(calls,1);assert.equal(reservations,4);
console.log('PASS: proxy auth, request caps, rate, daily, fail closed and app success');
