// OFFLINE BOOKINGS: verifies Razorpay Checkout signature and the captured payment with Razorpay.
const {db,json,method,body,paymentDetails}=require('../_consult');
const {assertRazorpayConfig}=require('../_config');
const crypto=require('node:crypto');

module.exports=async function(req,res){
  if(!method(req,res,['POST']))return;
  try{
    assertRazorpayConfig();
    const b=await body(req),orderId=String(b.razorpay_order_id||''),paymentId=String(b.razorpay_payment_id||''),signature=String(b.razorpay_signature||'');
    if(!/^order_[A-Za-z0-9]+$/.test(orderId)||!/^pay_[A-Za-z0-9]+$/.test(paymentId)||! /^[a-f0-9]{64}$/i.test(signature)||!process.env.RAZORPAY_KEY_SECRET)return json(res,400,{error:'Invalid payment confirmation'});
    const expected=crypto.createHmac('sha256',process.env.RAZORPAY_KEY_SECRET).update(`${orderId}|${paymentId}`).digest();
    const received=Buffer.from(signature,'hex');
    if(received.length!==expected.length||!crypto.timingSafeEqual(received,expected))return json(res,400,{error:'Payment could not be verified'});
    const {data:attempt,error}=await db().from('offline_booking_payments').select('id,reference,razorpay_order_id,booking_fee_paise').eq('razorpay_order_id',orderId).maybeSingle();
    if(error)throw error;
    if(!attempt)return json(res,400,{error:'Payment could not be matched to this booking'});
    const payment=await paymentDetails(paymentId);
    if(payment.order_id!==orderId||Number(payment.amount)!==9900||Number(payment.amount)!==Number(attempt.booking_fee_paise)||payment.currency!=='INR'||payment.status!=='captured')return json(res,400,{error:'Payment could not be verified'});
    const {data:result,error:confirmError}=await db().rpc('confirm_offline_booking_payment',{
      p_order_id:orderId,p_payment_id:paymentId,p_amount_paise:Number(payment.amount),p_currency:payment.currency
    });
    if(confirmError)throw confirmError;
    if(!result)return json(res,400,{error:'Payment could not be matched to this booking'});
    if(result.status==='refund_required'||result.status==='refunded')return json(res,409,{status:result.status,booking_status:result.booking_status,reference:result.reference,error:result.status==='refunded'?'This additional payment is already marked refunded. Your original booking remains unchanged.':'An additional payment was received and flagged for refund review. Your original booking remains unchanged.'});
    if(result.status==='payment_conflict')return json(res,409,{status:result.status,booking_status:result.booking_status,reference:result.reference,error:'Payment was received, but the slot could not be confirmed. The clinic will contact you shortly.'});
    if(!['paid_pending_confirmation','confirmed'].includes(result.status))return json(res,409,{status:result.status,reference:result.reference,error:'Payment was received, but the booking needs clinic assistance.'});
    json(res,200,{status:result.status,booking_status:result.booking_status||'new',reference:result.reference,dept:result.dept,date:result.date,time:String(result.time).slice(0,5),payment_timestamp:result.payment_timestamp});
  }catch(e){json(res,500,{error:'Payment verification is pending. Please do not pay again; try verification again shortly.'});}
};
