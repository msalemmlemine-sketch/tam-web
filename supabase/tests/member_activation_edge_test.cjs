const assert = require('node:assert/strict');
const fs = require('node:fs');
const {stripTypeScriptTypes} = require('node:module');
const vm = require('node:vm');
const member = {member_key:'27b4d1ba-70ef-46e5-b420-2562e0818e92',login_name:'fixture', member_name:'تجريبي'};
let serve;let actor;let eligible;let created=0;let seenPassword;
function profileQuery() {
  const data = actor === 'created'
    ? {role:'member', username:member.login_name, member_sync_uuid:member.member_key,is_active:true,must_change_password:true}
    : {role:actor,is_active:actor!=='inactive'};
  return {select: () => ({eq: (_,id) => ({maybeSingle:async()=>({
    data: id==='created' ? {role:'member', username:member.login_name,member_sync_uuid:member.member_key, is_active:true,must_change_password:true} : data,
    error:null
  })})})};
}
const deps={
  Response,crypto,console,
  Deno:{serve:fn=>serve=fn,env:{get:key=>key}},
  createClient:(_,key)=>key === 'SUPABASE_ANON_KEY'
    ? {auth:{getUser:async()=>({data:{user:{id:'actor'}}})},rpc:async()=>({data:eligible?[member]:[],error:null})}
    : {from:profileQuery, auth:{admin:{
        createUser:async input=>{
          created++; seenPassword=input.password; eligible=false;
          assert.equal(input.app_metadata.tam_purpose,'staff_issued_member');
          assert.equal(input.app_metadata.tam_member_sync_uuid,member.member_key);
          return {data:{user:{id:'created'}},error:null};
        },
    }}}
};
const ts=fs.readFileSync(__dirname+'/../functions/issue-member-access/index.ts','utf8').replace(/^import[^\n]+\n/,'');
vm.runInNewContext(stripTypeScriptTypes(ts), deps);
const send = (action, authorization=true) => serve(new Request('https://example.invalid', {
  method:'POST',headers:authorization?{Authorization:'Bearer fixture-token'}:{},
  body:JSON.stringify({action, member_key:member.member_key}),
}));
(async()=>{
  const pre=await serve(new Request('https://example.invalid',{method:'OPTIONS'}));
  assert.equal(pre.status,204); assert.equal(pre.headers.get('access-control-allow-origin'),'*');
  assert.equal((await send('issue_member',false)).status,401);
  for (const role of ['member','organization_secretary','inactive']) {
    actor=role; assert.equal((await send('issue_member')).status,403);
  }
  assert.equal(created,0);
  actor='administrator'; eligible=true;
  const list=await send('list_pending_members');
  assert.equal((await list.json()).members[0].login_name,'fixture');
  let issue=await send('issue_member');
  assert.equal(issue.status,200); assert.equal(issue.headers.get('cache-control'),'no-store');
  const result=await issue.json();
  assert.equal(result.temporary_password,seenPassword); assert.equal(seenPassword.length,36);
  assert.equal((await send('issue_member')).status,409); assert.equal(created,1);
  eligible=true;const second=await (await send('issue_member')).json();
  assert.notEqual(second.temporary_password,result.temporary_password);
  console.log('Edge: CORS, administrator-only access, one-time response and retry tests passed.');
})().catch(e=>{console.error(e);process.exit(1)});
