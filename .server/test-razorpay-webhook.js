const assert=require('node:assert/strict');
const crypto=require('node:crypto');
const helperPath=require.resolve('./_consult');
const calls={db:0,paymentDetails:0,rpc:0,razorpay:0,jobs:0};

process.env.VERCEL_ENV='preview';
process.env.RAZORPAY_KEY_ID='rzp_test_synthetic';
process.env.RAZORPAY_KEY_SECRET='synthetic-key-secret';
process.env.RAZORPAY_WEBHOOK_SECRET='synthetic-webhook-secret';

const query={
  select(){return this;},
  eq(){return this;},
  async maybeSingle(){
    return {
      data:{id:'offline-attempt',reference:'NV-TEST01',razorpay_order_id:'order_synthetic',booking_fee_paise:9900},
      error:null
    };
  }
};
const fakeHelpers={
  db(){
    calls.db++;
    return {
      from(table){
        assert.equal(table,'offline_booking_payments');
        return query;
      },
      async rpc(name,args){
        calls.rpc++;
        assert.equal(name,'confirm_offline_booking_payment');
        assert.deepEqual(args,{
          p_order_id:'order_synthetic',
          p_payment_id:'pay_synthetic',
          p_amount_paise:9900,
          p_currency:'INR'
        });
        return {data:{status:'confirmed',booking_status:'confirmed',reference:'NV-TEST01'},error:null};
      }
    };
  },
  async paymentDetails(paymentId){
    calls.paymentDetails++;
    assert.equal(paymentId,'pay_synthetic');
    return {id:paymentId,order_id:'order_synthetic',amount:9900,currency:'INR',status:'captured'};
  },
  async razorpay(){calls.razorpay++;throw new Error('Unexpected provider request');},
  async sendConsultationJobs(){calls.jobs++;}
};

require.cache[helperPath]={
  id:helperPath,
  filename:helperPath,
  loaded:true,
  exports:fakeHelpers
};

const webhook=require('../api/razorpay-webhook');
const raw=Buffer.from(
  '{\n  \"event\":\"payment.captured\",\n  \"payload\":{\"payment\":{\"entity\":{\"id\":\"pay_synthetic\",\"order_id\":\"order_synthetic\",\"amount\":9900,\"currency\":\"INR\",\"status\":\"captured\"}}}\n}'
);
const signature=crypto.createHmac('sha256',process.env.RAZORPAY_WEBHOOK_SECRET).update(raw).digest('hex');

async function send(body,header,url='https://local.test/api/razorpay-webhook') {
  const headers={'content-type':'application/json'};
  if(header!==undefined)headers['x-razorpay-signature']=header;
  const request=new Request(url,{method:'POST',headers,body});
  const response=await webhook.fetch(request);
  return {status:response.status,body:await response.json()};
}

async function main() {
  const missing=await send(raw);
  assert.equal(missing.status,401);
  const invalid=await send(raw,'0'.repeat(64));
  assert.equal(invalid.status,401);
  const altered=await send(Buffer.from(raw.toString().replace('\"event\"','\"event\" ')),signature);
  assert.equal(altered.status,401,'Signature must be checked against the exact raw bytes');
  assert.equal(calls.db,0);
  assert.equal(calls.paymentDetails,0);

  const queryAttempt=await send(raw,undefined,'https://local.test/api/razorpay-webhook?__dispatch=consultation-admin');
  assert.equal(queryAttempt.status,401,'Dispatch parameters must not bypass webhook authentication');
  const accepted=await send(raw,signature,'https://local.test/api/razorpay-webhook?__dispatch=consultation-admin');
  assert.equal(accepted.status,200);
  assert.deepEqual(accepted.body,{received:true,payment_received:true,status:'confirmed',reference:'NV-TEST01'});
  assert.equal(calls.paymentDetails,1);
  assert.equal(calls.rpc,1);
  assert.equal(calls.razorpay,0);
  assert.equal(calls.jobs,0);

  const get=await webhook.fetch(new Request('https://local.test/api/razorpay-webhook'));
  assert.equal(get.status,405);
  assert.equal(get.headers.get('allow'),'POST');
  console.log('Webhook signature, raw-body, mocked-payment, and method tests passed.');
}

main().catch(error=>{
  console.error(error);
  process.exitCode=1;
});
