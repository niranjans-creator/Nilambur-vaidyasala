// OFFLINE BOOKINGS: reserve a clinic slot and create the fixed ₹99 booking-fee order.
const {db,json,method,body,text,phone,rateLimit,getUser,razorpay}=require('../.server/_consult');
const {assertRazorpayConfig}=require('../.server/_config');

module.exports=async function(req,res){
  if(!method(req,res,['POST']))return;
  try{
    assertRazorpayConfig();
    if(!await rateLimit(req))return json(res,429,{error:'Please wait before trying again'});
    const b=await body(req);
    if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(String(b.request_key||'')))return json(res,400,{error:'Booking request is invalid'});
    const appointmentDate=String(b.date||''),parsedDate=new Date(`${appointmentDate}T00:00:00Z`);
    if(!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(appointmentDate)||!Number.isFinite(parsedDate.getTime())||parsedDate.toISOString().slice(0,10)!==appointmentDate||!/^(?:[01][0-9]|2[0-3]):(?:00|30)$/.test(String(b.time||'')))return json(res,400,{error:'Choose a valid appointment time'});
    if(b.age===undefined||b.age===null||!Number.isInteger(Number(b.age))||Number(b.age)<0||Number(b.age)>120)return json(res,400,{error:'Enter a valid age'});
    const name=text(b.name,100,true),patientPhone=phone(b.phone),note=text(b.note||'',500);
    const user=await getUser(req);
    const {data:reservation,error}=await db().rpc('reserve_offline_booking',{
      p_request_key:b.request_key,
      p_dept:text(b.dept,80,true),
      p_date:b.date,
      p_time:b.time,
      p_name:name,
      p_age:Number(b.age),
      p_phone:patientPhone,
      p_note:note,
      p_user_id:user?.id||null
    });
    if(error)throw error;
    const held=Array.isArray(reservation)?reservation[0]:reservation;
    if(!held)return json(res,409,{error:'That appointment time is unavailable. Please choose another slot.',slot_taken:true});
    if(held.reservation_status!=='reserved'&&held.reservation_status!=='order_created')return json(res,409,{error:'This reservation has expired. Please try again.',slot_taken:true});
    let orderId=held.razorpay_order_id;
    if(!orderId){
      const order=await razorpay('orders',{method:'POST',body:JSON.stringify({
        amount:9900,currency:'INR',receipt:held.reference.slice(0,40),
        notes:{offline_booking_id:held.id,reference:held.reference}
      })});
      orderId=order.id;
      const {data:attached,error:attachError}=await db().rpc('attach_offline_booking_order',{p_reservation_id:held.id,p_order_id:orderId});
      if(attachError)throw attachError;
      if(attached!==true)return json(res,409,{error:'The reservation expired before payment could start. Please choose the slot again.',slot_taken:true});
    }
    json(res,201,{
      reference:held.reference,
      razorpay_order_id:orderId,
      amount:9900,
      currency:'INR',
      key_id:process.env.RAZORPAY_KEY_ID,
      clinic_name:'Nilambur Vaidyasala',
      patient:{name,phone:patientPhone},
      expires_at:held.expires_at
    });
  }catch(e){
    if(e.status===401)return json(res,401,{error:'Razorpay authentication failed. Check the server payment credentials.'});
    json(res,500,{error:'Could not start payment. Please try again or call the clinic.'});
  }
};
