const assert=require('node:assert/strict');
const helperPath=require.resolve('./_consult');
const calls={admin:0,db:0};

process.env.VERCEL_ENV='preview';
process.env.RAZORPAY_KEY_ID='rzp_test_synthetic';
process.env.RAZORPAY_KEY_SECRET='synthetic-key-secret';

const fakeHelpers={
  async isAdmin(req){
    calls.admin++;
    assert.equal(req.headers.authorization,undefined);
    return null;
  },
  json(res,status,body){
    res.statusCode=status;
    res.body=body;
    return res;
  },
  method(){return true;},
  async body(req){return req.body||{};},
  validUuid(){return false;},
  db(){calls.db++;throw new Error('Unauthorized route reached database');},
  async paymentDetails(){throw new Error('Invalid payment reached provider');},
  async ensureGoogleMeeting(){throw new Error('Unexpected meeting call');},
  async sendConsultationJobs(){throw new Error('Unexpected email-job call');}
};

require.cache[helperPath]={
  id:helperPath,
  filename:helperPath,
  loaded:true,
  exports:fakeHelpers
};

const admin=require('../api/consultation-admin');
const payments=require('../api/verify-consultation');

async function invoke(handler,query={},method='GET') {
  const res={status(code){this.statusCode=code;return this;},json(data){this.body=data;return this;}};
  await handler({method,url:`/api/test?${new URLSearchParams(query)}`,query,headers:{}},res);
  return res;
}

async function main() {
  const adminDefault=await invoke(admin);
  assert.equal(adminDefault.statusCode,403);
  const settingsDispatch=await invoke(admin,{__dispatch:'settings'});
  assert.equal(settingsDispatch.statusCode,403,'Settings dispatch must retain admin authorization');
  assert.equal(calls.admin,2);

  const onlineVerification=await invoke(payments,{},'POST');
  assert.equal(onlineVerification.statusCode,400);
  const offlineVerification=await invoke(payments,{__dispatch:'offlineBooking'},'POST');
  assert.equal(offlineVerification.statusCode,400,'Offline-payment dispatch must retain signature verification');
  const inheritedRoute=await invoke(payments,{__dispatch:'constructor'},'POST');
  assert.equal(inheritedRoute.statusCode,404);
  assert.equal(calls.db,0,'Unauthorized dispatches must not touch database operations');
  console.log('Dispatch authorization and payment-signature boundary tests passed.');
}

main().catch(error=>{
  console.error(error);
  process.exitCode=1;
});
