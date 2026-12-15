/* UI-only translations. Authentication decisions remain in each page. */
(function(){
 const messages={
 'Error!':'خطأ!',
 'Success!':'تم بنجاح!',
 'Log In':'تسجيل الدخول',
 'Logging In...':'جارٍ تسجيل الدخول...',
 'Sign Up':'إنشاء حساب',
 'Creating Account...':'جارٍ إنشاء الحساب...',
 'Device limit reached. Please log out from another device before signing in here.':'بلغت الحد المسموح للأجهزة. سجّل الخروج من جهاز آخر قبل تسجيل الدخول هنا.',
 'Device limit reached. Please log out from one of your other devices before signing in here.':'بلغت الحد المسموح للأجهزة. سجّل الخروج من أحد أجهزتك الأخرى قبل تسجيل الدخول هنا.',
 'Could not restore your previous session. Please check your internet connection and refresh the page or log in again.':'تعذّر استعادة جلستك السابقة. تحقق من اتصال الإنترنت وحدّث الصفحة أو سجّل الدخول مجدداً.',
 'Invalid email or password. Please try again.':'البريد الإلكتروني أو كلمة المرور غير صحيحة. حاول مجدداً.',
 'Password reset link sent! Please check your email.':'تم إرسال رابط إعادة تعيين كلمة المرور. تحقق من بريدك الإلكتروني.',
 'Could not send reset link. Please check the email address.':'تعذّر إرسال رابط إعادة تعيين كلمة المرور. تحقق من عنوان البريد الإلكتروني.',
 'Password updated successfully! You can now log in.':'تم تحديث كلمة المرور بنجاح. يمكنك تسجيل الدخول الآن.',
 'Failed to update password. Please try again.':'تعذّر تحديث كلمة المرور. حاول مجدداً.',
 'All fields are required.':'جميع الحقول مطلوبة.',
 'This email is already linked to an account. Please log in or use a different email.':'هذا البريد مرتبط بحساب سابق. سجّل الدخول أو استخدم بريداً آخر.',
 'Account created successfully! Please check your email to confirm your account, then you can log in.':'تم إنشاء الحساب بنجاح! تحقق من بريدك الإلكتروني لتأكيد الحساب، ثم سجّل الدخول.',
 'This email address is already in use. Please log in or use a different email.':'هذا البريد الإلكتروني مستخدم مسبقاً. سجّل الدخول أو استخدم بريداً آخر.',
 'The password is too weak. It should be at least 6 characters long.':'كلمة المرور ضعيفة. يجب ألا تقل عن 6 أحرف.',
 'Please confirm your email before logging in.':'يرجى تأكيد بريدك الإلكتروني قبل تسجيل الدخول.',
 'Too many requests. Please try again later.':'طلبات كثيرة خلال وقت قصير. حاول لاحقاً.',
 'Connection problem. Please check your internet and try again.':'مشكلة في الاتصال. تحقق من الإنترنت وحاول مجدداً.',
 'Please enter a valid email address.':'يرجى إدخال عنوان بريد إلكتروني صحيح.',
 'Could not create user account. Please try again.':'تعذّر إنشاء الحساب. حاول مجدداً.',
 'Login failed, please try again.':'تعذّر تسجيل الدخول. حاول مجدداً.',
 'An unexpected error occurred. Please try again.':'حدث خطأ غير متوقع. حاول مجدداً.'
 };
 function known(message){return Object.prototype.hasOwnProperty.call(messages,message);}
 function friendly(message){
  const m=String(message||'');if(known(m))return m;const lower=m.toLowerCase();
  if(lower.includes('email not confirmed')||lower.includes('email_not_confirmed'))return 'Please confirm your email before logging in.';
  if(lower.includes('rate limit')||lower.includes('too many requests')||lower.includes('over_email_send_rate_limit'))return 'Too many requests. Please try again later.';
  if(lower.includes('failed to fetch')||lower.includes('network')||lower.includes('timeout'))return 'Connection problem. Please check your internet and try again.';
  if(lower.includes('invalid email')||lower.includes('email address is invalid'))return 'Please enter a valid email address.';
  return 'An unexpected error occurred. Please try again.';
 }
 function set(node,message){const en=friendly(message);window.QzI18n.setText(node,messages[en],en);}
 window.QzAuthUI=Object.freeze({set,friendly});
})();