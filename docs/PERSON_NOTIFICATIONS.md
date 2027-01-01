# صورة الشخص في التنبيهات

أي تنبيه وراءه شخص يظهر بصورة بروفايله كبيرة، وأيقونة تمرين صغيرة في زاويتها، واسمه عنوان التنبيه. من ليست له صورة يظهر أول حرف من اسمه. تنبيهات التطبيق نفسه تبقى بأيقونة تمرين.

## ما المطلوب قبل الإصدار

1. انشر `send-push`، ثم شغّل `docs/go-live-2026-12-31-prod-bundle.sql` ثم ملف الفحص بعده. هذه خطوات الإصدار نفسها، والترتيب بين الاثنين لا يهم لهذه الميزة.
2. فعّل **Communication Notifications** على معرّفي التطبيق: `com.businessech.tmrin` و`com.businessech.tmrin.staging`. التوقيع التلقائي في Xcode يضيفها وحده عند أول Archive بالحساب المدفوع.
3. للتطبيق إضافة جديدة اسمها `TamrinNotificationService`، ومعرّفها معرّف التطبيق وبعده `.notifications`. التوقيع التلقائي يسجّلها أيضًا. لا يلزم تعديل `Config/Local.xcconfig`.

بدون الخطوة 2 لا يتعطل شيء: تصل التنبيهات بالاسم والكلام نفسه تحت أيقونة التطبيق.

## أي التنبيهات

| وراءها شخص | الصورة والاسم |
| --- | --- |
| `member_registered` `member_added_guests` `member_declined` `member_waitlisted` `waitlist_left` `registration_requested` | اللاعب |
| `member_joined_workspace` `workspace_join_requested` | من انضم أو طلب الانضمام |
| `payment_submitted` `payment_declared` `payment_paid` | من دفع |
| `registration_reacted` `lineup_thought_reacted` `lineup_thought_replied` `match_award_cheered` | من تفاعل أو ردّ أو هنّأ |
| `registration_accepted` `workspace_join_accepted` `added_to_event` `payment_confirmed` `payment_rejected` `payment_reminder` `match_award_nominated` | المشرف |
| `match_award_waiting` | المرشح الناقص إن كان واحدًا. إن كانوا أكثر يبقى بأيقونة التطبيق |

كل ما عداها من التطبيق: نزول التمرين وفتح التسجيل وعدّاد المقاعد والإلغاء والتشكيلة والتصويت ونتيجته واسترجاع المبلغ. ومن بينها `waitlist_promoted` عمدًا: لا يُقال من ترك مقعده.

## كيف تعمل

1. `push_outbox.actor_id` هو الشخص. الأنواع التي لم تكن تكتبه تملؤه قاعدة البيانات لحظة إضافة الصف (`20270101100000_pushes_say_who_is_behind_them.sql`).
2. `send-push` يجعل الاسم عنوانًا وما فعله نصًا (`deedOf` في `copy.ts`)، ويرسل معه `person` و`mutable-content` (`apnsPayload` في `apns.ts`).
3. `TamrinNotificationService` ينزّل الصورة قبل ظهور التنبيه ويسلّمه للنظام كرسالة من صاحبه (`NotificationShared/PersonNotification.swift`). إن تأخرت الصورة 12 ثانية أو لم تصل يظهر الحرف الأول.

iOS يكتب اسم المرسل مكان العنوان دائمًا، ولذلك صار الكلام يُقرأ بعد الاسم: «فهد» ثم «سجّل في تمرين الخميس ⚽». النسخ القديمة والويب يعرضان الاسم والكلام نفسه بدون الصورة.

لنوع جديد وراءه شخص: أضف نصه في `deedOf`، واكتب `actor_id` في الصف. لا قائمة أخرى تُعدّل.

Apple تصف هذا الشكل للرسائل والمكالمات. إن اعترضت المراجعة فاحذف `com.apple.developer.usernotifications.communication` من `Sirr/Sirr.entitlements` ومن `scripts/check-signing-capabilities.sh`، فتعود الأيقونة ويبقى كل شيء آخر.

## التجربة

بيانات محلية، بدون سيرفر. على المحاكي، بعد إضافة سطر المحاكي من `docs/PERSONAL_TEAM.md` لمن يوقّع بالحساب المجاني:

- `-demoMemberFixture -demoPush people`: كل مرة تخرج من التطبيق يصلك تنبيه شخص جديد.
- `-demoPush member_declined,payment_paid`: أنواع محددة بعد ثوانٍ من الفتح.
- مع `-demoAll` سجّل في تمرين لا تشرف عليه أو اعتذر عنه: يصلك ما يصل مشرفه، بصورتك.

التنبيه المحلي لا يمر على الإضافة، فالتجربة تستدعي الكود نفسه مباشرة. و`xcrun simctl push` لا يشغّلها كذلك.

الاختبارات: `copy_test.ts` و`apns_test.ts` في `supabase/functions/send-push`، و`supabase/tests/pushes_say_who_is_behind_them_test.sql`.
