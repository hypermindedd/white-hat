import {readFile} from 'node:fs/promises';
import {request} from 'node:https';
import {resolve} from 'node:path';
import {createInterface} from 'node:readline/promises';
import {spawnSync} from 'node:child_process';

// Local White Hat pilot only. Never print or persist the new password.
const origin='https://127.0.0.1:28443';
const realm='/admin/realms/whitehat-local';
const username='wh-local-owner';
const state=resolve(process.argv[2]||process.env.WH_LOCAL_STATE||'build/local-staging');
async function main(){
 const [ca,env]=await Promise.all([readFile(resolve(state,'ca.crt')),readFile(resolve(state,'credentials.env'),'utf8')]);
 const admin=env.match(/^WH_LOCAL_ADMIN_PASSWORD=([a-f0-9]{48})\r?$/m)?.[1];
 if(!admin)throw Error('Missing local administrator credential; no change made.');
 function call(method,path,{token,data,contentType='application/json'}={}){
  return new Promise((ok,fail)=>{
   const headers={Accept:'application/json'};
   if(token)headers.Authorization='Bearer '+token;
   if(data!==undefined){headers['Content-Type']=contentType;headers['Content-Length']=Buffer.byteLength(data);}
   const req=request(new URL(path,origin),{method,ca,headers},res=>{
    let body='';res.setEncoding('utf8');res.on('data',s=>body+=s);res.on('error',fail);
    res.on('end',()=>{if(res.statusCode<200||res.statusCode>=300)return fail(Error(method+' failed (HTTP '+res.statusCode+')'));try{ok(body?JSON.parse(body):undefined);}catch{fail(Error('Invalid identity provider response'));}});
   });req.on('error',fail);req.setTimeout(8000,()=>req.destroy(Error('Local Keycloak timeout')));req.end(data);
  });
 }
 const {access_token:token}=await call('POST','/realms/master/protocol/openid-connect/token',{data:new URLSearchParams({client_id:'admin-cli',grant_type:'password',username:'wh-local-admin',password:admin}).toString(),contentType:'application/x-www-form-urlencoded'});
 if(!token)throw Error('Administrator authentication failed');
 const matches=await call('GET',realm+'/users?'+new URLSearchParams({username,exact:'true'}),{token});
 if(matches.length!==1||matches[0].username!==username||!matches[0].enabled||!matches[0].id)throw Error('Expected enabled owner not found; no change made.');
 const owner=matches[0]; const target=realm+'/users/'+encodeURIComponent(owner.id);
 if(!process.stdin.isTTY)throw Error('Run interactively in Terminal; no password accepted through arguments or pipes.');
 const rl=createInterface({input:process.stdin,output:process.stdout,terminal:false});
 let newPassword,confirmation;
 try{
  const approved=await rl.question('Existing owner: '+owner.username+' ('+(owner.email||'no email')+'). Type YES to reset this exact account: ');
  if(approved!=='YES')throw Error('Cancelled; no change made.');
  const restore=()=>spawnSync('stty',['echo'],{stdio:['inherit','ignore','inherit']});
  if(spawnSync('stty',['-echo'],{stdio:['inherit','ignore','inherit']}).status!==0)throw Error('Could not hide password input; no change made.');
  const interrupt=()=>{restore();process.exit(130);};
  process.once('SIGINT',interrupt);process.once('SIGTERM',interrupt);
  try{newPassword=await rl.question('New password (hidden): ');process.stdout.write('\n');confirmation=await rl.question('Repeat new password (hidden): ');process.stdout.write('\n');}
  finally{restore();process.removeListener('SIGINT',interrupt);process.removeListener('SIGTERM',interrupt);}
 }finally{rl.close();}
 if(newPassword!==confirmation||newPassword.length<12)throw Error('Passwords do not match or are shorter than 12 characters; no change made.');
 await call('PUT',target+'/reset-password',{token,data:JSON.stringify({type:'password',value:newPassword,temporary:false})});
 console.log('PASSWORD_UPDATE_ACCEPTED_BY_KEYCLOAK');
 const saved=await call('GET',target,{token});
 if(saved.id!==owner.id||saved.username!==owner.username||saved.email!==owner.email)throw Error('Password update accepted, but identity verification failed. Investigate before release.');
 console.log('OWNER_IDENTITY_UNCHANGED');
 try{await call('POST',target+'/logout',{token});console.log('KEYCLOAK_SESSIONS_LOGGED_OUT');}catch{console.log('WARNING: Password updated, session logout could not be confirmed.');}
 console.log('Open White Hat in a new private browser window and verify login with the new password. The original bootstrap credentials file is unchanged.');
}
main().catch(e=>{console.error('WHITEHAT_RESET:',e.code==='ENOENT'?'Run from the existing pilot root or pass its build/local-staging folder as argument.':e.message);process.exitCode=1;});
