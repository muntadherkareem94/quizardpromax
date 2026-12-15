
import { supabase } from './supabaseClient.js';
import { trackCheckout } from './meta-tracking.js';
import {tr,setLabel,readLabel} from './qz-payment-i18n.js';

// Shared standalone purchase launcher.
// Used by Store and the subscription popup.
// Actual card details are entered only on Al-Qaseh's hosted page.

let checkoutBusy = false;

function showCheckoutError(message) {
    const popupNotice =
        document.getElementById('qz-sub-message');

    const popupVisible =
        document.getElementById('qz-sub-overlay') &&
        !document.getElementById('qz-sub-overlay').hidden;

    const ar=({'Book ID is missing.':'معرّف الكتاب غير موجود.','Choose a valid book duration.':'اختر مدة وصول صالحة.','Please sign in before purchasing.':'سجّل الدخول قبل الشراء.'})[message] || 'تعذّر بدء شراء الكتاب. إذا كانت هناك عملية دفع سابقة، تحقق من حالتها قبل المحاولة مجدداً.';
    if (popupVisible && popupNotice) {
        setLabel(popupNotice,message,ar);
    } else {
        window.alert(tr(message,ar));
    }
}


export async function startStandaloneCheckout(bookId, button) {
    if (checkoutBusy) return;

    if (!bookId) {
        showCheckoutError('Book ID is missing.');
        return;
    }

    const months = Number(button?.dataset.qzBookMonths);

    if (![3, 6, 9, 12].includes(months)) {
        showCheckoutError('Choose a valid book duration.');
        return;
    }


    const { data: auth, error: authError } =
        await supabase.auth.getUser();

    if (authError || !auth?.user) {
        showCheckoutError('Please sign in before purchasing.');
        return;
    }

const proceed = window.confirm(tr(
    `Purchase this book for ${months} months?\n\n` +
    'Only this book will be unlocked. ' +
    'Premium and Platinum are not included.\n\n' +
    'You will be redirected to Al-Qaseh secure checkout.',
    'شراء هذا الكتاب لمدة '+months+' أشهر؟\n\nسيتم فتح هذا الكتاب فقط. لا يشمل الاشتراك في Premium أو Platinum.\n\nسيتم تحويلك إلى بوابة القاصة الآمنة للدفع.')
);


    if (!proceed) return;

    checkoutBusy = true;

    const originalText = readLabel(button);

    if (button) {
        button.disabled = true;
        setLabel(button,'Opening secure checkout...','جارٍ فتح بوابة الدفع الآمنة...');
    }

    try {
        const { data, error } = await supabase.functions.invoke(
            'alqaseh-start-book-checkout',
            {
       
body: {
    book_id: String(bookId),
    months
}

            }
        );

        if (error) {
            let message = error.message;

            // Where supported, include the backend's
            // explanatory error response.
            try {
                const details =
                    await error.context?.json?.();

                if (details?.error) {
                    message = details.error;
                }
            } catch (_) {
                // Keep the original error message.
            }

            throw Error(message);
        }

        if (!data?.checkout_url) {
            throw Error(
                data?.error || 'Secure checkout URL not available.'
            );
        }

        const checkout = new URL(data.checkout_url);

        const host = checkout.hostname.toLowerCase();

        if (
            checkout.protocol !== 'https:' ||
            !['https://pay-test.alqaseh.com', 'https://pay.alqaseh.com'].includes(checkout.origin) ||
            !checkout.pathname.startsWith('/pay/') || checkout.username || checkout.password
        ) {
            throw Error('Invalid payment destination.');
        }

        await trackCheckout(data.request_id);
        window.location.assign(checkout.href);

    } catch (error) {
        console.error('Standalone checkout:', error);

        showCheckoutError(
            'Could not start individual book purchase: ' +
            error.message
        );

        checkoutBusy = false;

        if (button) {
            button.disabled = false;
            setLabel(button,...originalText);
        }
    }
}

// Handles buttons created dynamically in both
// the Store and the Dashboard subscription modal.
document.addEventListener('click', event => {
    const button = event.target.closest(
        '[data-qz-buy-book]'
    );

    if (!button) return;

    event.preventDefault();

    startStandaloneCheckout(
        button.dataset.qzBuyBook,
        button
    );
});
