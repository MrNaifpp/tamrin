// type -> Arabic notification copy. This is the ONLY place push wording lives.
//
// No em dashes in any of it. Arabic joins clauses with «و» or ends them with a
// full stop; the dash is an English habit that reads as a foreign mark here.
export function copyFor(
  type: string,
  eventName: string,
  details: CopyDetails = {},
): { title: string; body: string } | null {
  switch (type) {
    case "match_award_nominate":
      return { title: "من كان نجمها؟ 🏆", body: `انتهى ${eventName}. رشّح ثلاثة لاعبين لرجل المباراة وخلّ الفريق يختار.` };
    case "match_award_vote":
      return { title: "صوّت لرجل المباراة 🏆", body: `وصلت ترشيحات ${eventName}. اختر نجمك؛ صوتك سرّي والتصويت مفتوح ساعة واحدة.` };
    case "match_award_result":
      return { title: "رجل المباراة انكشف 🏆", body: `انتهى تصويت ${eventName}. افتح وشوف مين طلع.` };
    case "match_award_won":
      return { title: "أنت رجل المباراة 🏆", body: `اختارك الفريق نجم ${eventName}. افتح وشوف بطاقتك.` };
    case "match_award_cheered":
      return { title: "الفريق يهنّيك 👏", body: `وصلتك تهاني على رجل المباراة في ${eventName}.` };
    case "payment_submitted":
      return {
        title: "طلب انضمام جديد 🎉",
        body: `وصلك طلب دفع جديد لـ ${eventName}. راجعه وأكّده 👍`,
      };
    case "payment_declared":
      return {
        title: "قطة بانتظار تأكيدك 💸",
        body: `لاعب يقول إنه حوّل قطة ${eventName}. راجعها وأكّدها 👍`,
      };
    case "payment_confirmed":
      return {
        title: "قطتك وصلت 💵",
        body: `أكد المشرف قطتك لـ ${eventName} وأمورك طيبة`,
      };
    case "payment_rejected":
      return {
        title: "القطة ما وصلت",
        body: `المشرف ما استلم قطتك لـ ${eventName}. مكانك محفوظ، افتح التمرين لدفع القطة مجددًا.`,
      };
    case "payment_paid":
      return {
        title: "وصلت قطة بالبطاقة 💳",
        body: `لاعب دفع قطة ${eventName} بالبطاقة وتأكد مقعده تلقائيًا.`,
      };
    case "refund_issued":
      return {
        title: "رجعت لك قطتك 💳",
        body: `استرجعنا قطة ${eventName} إلى بطاقتك. تصل خلال أيام قليلة حسب بنكك.`,
      };
    case "refund_failed":
      return {
        title: "استرداد متعثر",
        body: `تعذّر إرجاع قطة ${eventName} لأحد اللاعبين. راجع لوحة MyFatoorah.`,
      };
    case "payment_problem":
      return {
        title: "دفعة تحتاج مراجعة",
        body: `وصل مبلغ لـ ${eventName} يحتاج مراجعة. راجع لوحة MyFatoorah.`,
      };
    case "registration_reminder":
      return {
        title: "باقي مكانك ⚽",
        body: `باقي ما سجّلت في ${eventName}، احجز مكانك قبل ما تكتمل المقاعد.`,
      };
    case "payment_reminder":
      return {
        title: "تذكير بالقطة 💸",
        body: `المشرف يذكّرك بقطة ${eventName}. سدّدها قبل الموعد 🙏`,
      };
    case "event_reminder":
      return {
        title: "تذكير بتمرينك ⏰",
        body: `لا تنسى ${eventName} القادم. نشوفك في الملعب🏃‍♂️`,
      };
    case "event_opened":
      return {
        title: "انفتح التسجيل ⚽",
        body: `انفتح التسجيل لتمرين ${eventName}. احجز مكانك.`,
      };
    case "registration_requested":
      return {
        title: "طلب تسجيل جديد 🙋",
        body: `وصلك طلب تسجيل في ${eventName}. افتح التمرين وراجع الطلبات.`,
      };
    case "registration_accepted":
      return {
        title: "قُبل طلبك ✅",
        body: `أنت الآن في قائمة ${eventName}. نشوفك في الملعب 🏃‍♂️`,
      };
    case "event_invited":
      return {
        title: "جتك دعوة للتمرين ⚽",
        body: `دعاك المشرف لحضور ${eventName}، افتح التطبيق لتأكيد حضورك.`,
      };
    case "event_fill_25":
      return {
        title: "التمرين بدأ يمتلئ ⚽",
        body: `ربع مقاعد ${eventName} انحجزت`,
      };
    case "event_fill_50":
      return {
        title: "نص العدد اكتمل 🔥",
        body: `نص مقاعد ${eventName} انحجزت`,
      };
    case "event_fill_75":
      return {
        title: "٣ أرباع المقاعد راحت ⏳",
        body: `${eventName} قارب يكتمل. باقي ربع المقاعد.`,
      };
    case "event_full":
      return {
        title: "اكتمل العدد 🎉",
        body: `امتلأت مقاعد ${eventName}`,
      };
    case "lineup_published":
      return {
        title: "نزلت التشكيلة🔥",
        body: "ادخل التطبيق وشف فريقك ومركزك، واكتب خاطرتك عن التشكيلة",
      };
    case "registration_reacted":
      return {
        title: "تفاعلوا مع تسجيلك 👏",
        body: `وصلك تفاعل على تسجيلك في ${eventName}`,
      };
    case "lineup_thought_reacted":
      return {
        title: "تفاعلوا مع خاطرتك 🔥",
        body: `وصلك تفاعل على خاطرتك في تشكيلة ${eventName}`,
      };
    case "lineup_thought_replied":
      return {
        title: "رد على خاطرتك 💬",
        body: `وصلك رد على خاطرتك في تشكيلة ${eventName}`,
      };
    case "seat_available":
      return {
        title: "توفر مقعد الآن 🎟️",
        body: `توفر مقعد في ${eventName}. احجزه قبل ما يروح.`,
      };
    case "waitlist_promoted":
      return {
        title: "لاعب اعتذر، أنت في القائمة✨",
        body: "انضممت من قائمة الانتظار إلى القائمة الرئيسية. جهز عمرك 🏃‍♂️",
      };
    case "waitlist_promoted_unpaid":
      return {
        title: "لاعب اعتذر، أنت في القائمة✨",
        body: `انضممت إلى القائمة الرئيسية في ${eventName}. لا تنسَ تدفع القطة 💳`,
      };
    // Named since 20261217100000, with the reserve player who took the seat
    // when one did. Older rows carry no actor and keep the old wording.
    case "member_declined": {
      const name = details.actorName?.trim();
      if (!name) {
        return {
          title: "اعتذر لاعب 🏳️",
          body: `اعتذر أحد اللاعبين عن ${eventName}، افتح التمرين لمراجعة القائمة.`,
        };
      }
      const sub = details.subjectName?.trim();
      return {
        title: "اعتذر لاعب 🏳️",
        body: sub
          ? `${name} اعتذر عن ${eventName}، ودخل مكانه ${sub} من الاحتياط.`
          : `${name} اعتذر عن ${eventName}.`,
      };
    }
    // To the players already seated, when the reserve list filled a full
    // exercise straight back up (20261217100000).
    case "seat_refilled":
      return {
        title: "تغيير في القائمة 🔁",
        body: `${playerName(details)} اعتذر عن ${eventName}، ودخل مكانه ${details.subjectName?.trim() || "لاعب"} من الاحتياط.`,
      };
    // To the owner, when somebody joins an open group through its link
    // (20261217100000). Approval groups send workspace_join_requested instead.
    case "member_joined_workspace":
      return {
        title: "عضو جديد 👋",
        body: `${playerName(details)} انضم إلى ${groupName(details) || "مجموعتك"}.`,
      };
    // A reserve place is not a seat, so it is not a «تسجيل جديد»: the
    // organizer watches the queue grow without mistaking it for a registration.
    case "member_waitlisted":
      return {
        title: "احتياط جديد 🕒",
        body: `${playerName(details)} سجّل احتياط في ${eventName}`,
      };
    // Named, unlike member_declined: nobody's seat moved, so the only thing
    // worth knowing is who is no longer waiting.
    case "waitlist_left":
      return {
        title: "اعتذار من الاحتياط",
        body: `${playerName(details)} اعتذر عن ${eventName}، وكان في الاحتياط.`,
      };
    // To the whole group, once, when a full exercise opens up again. The words
    // never change: no name, and no count that a second withdrawal would date.
    case "seat_reopened":
      return {
        title: "باقي مكان 🎟️",
        body: `لاعب اعتذر عن ${eventName}، وباقي مكان. الحق عليه.`,
      };
    // Joining the group itself, where the organizer admits people by hand.
    // These two name the group, not an exercise: the row's event is only where
    // a tap should land.
    case "workspace_join_requested": {
      // Not «لاعب» alone: he is not one of the group's players yet.
      const who = details.actorName?.trim() || "لاعب جديد";
      const group = groupName(details);
      return {
        title: "طلب انضمام 🙋",
        body: `${who} يبغى ينضم ${group ? `لـ ${group}` : "لمجموعتك"}. ادخل ورد عليه.`,
      };
    }
    case "workspace_join_accepted":
      return {
        title: "حيّاك معنا 🎉",
        body: `قُبل طلبك في ${groupName(details) || "المجموعة"}. سجّل في التمرين الجاي.`,
      };
    case "event_cancelled":
      return {
        title: "تمرين هذا الأسبوع متخطّى",
        body: `أُلغي ${eventName}. افتح التمرين لمعرفة السبب والتفاصيل.`,
      };
    case "member_registered": {
      const guests = details.guestCount ?? 0;
      const verb = guests > 0 ? `سجّل ومعه ${guestPhrase(guests)}` : "سجّل";
      return {
        title: "تسجيل جديد ⚽",
        body: registrationBody(details, verb, eventName),
      };
    }
    case "member_added_guests":
      return {
        title: "تسجيل جديد ⚽",
        body: registrationBody(
          details,
          `سجّل ${guestPhrase(details.guestCount ?? 1)}`,
          eventName,
        ),
      };
    // The organizer picked this player while creating the event. They are
    // invited, not seated: registering is still theirs to do.
    case "added_to_event":
      return {
        title: "دعوة جديدة ⚽",
        body: `${details.actorName?.trim() || "المشرف"} أضافك إلى «${eventName}». سجّل مكانك 👍`,
      };
    // The ratings pushes (20261216120000). None of them names a rater: the
    // actor is the player being rated, never who rated him.
    //
    // To the group when three teammates rated one player inside a day. No
    // count in the words: the push asks for a rating, it does not report one.
    case "rating_momentum": {
      const group = groupName(details);
      return {
        title: `${playerName(details)} عليه زخم تقييمات 🔥`,
        body: `الشباب${group ? ` في ${group}` : ""} قاعدين يقيّمونه اليوم. وش تقييمك أنت؟`,
      };
    }
    // To the group, ten minutes after its man of the match was announced.
    case "match_award_rerate":
      return {
        title: `${playerName(details)} رجل المباراة 🏆`,
        body: `بعد المستوى اللي قدّمه${eventName ? ` في ${eventName}` : ""}، ودّك تغيّر تقييمه؟`,
      };
    // To one member who has rated nobody for fourteen days.
    case "rating_reminder": {
      const group = groupName(details);
      return {
        title: "من زمان ما قيّمت ⭐",
        body: `ودّك تاخذ لفّة على الشباب${group ? ` في ${group}` : ""}؟ تقييمك يفرق معهم.`,
      };
    }
    default:
      return null;
  }
}

// What the queue row carries beyond its type, for copy that names who acted.
export type CopyDetails = {
  actorName?: string | null;
  guestCount?: number | null;
  fillPct?: number | null;
  // The group, for the pushes about joining it rather than an exercise.
  workspaceName?: string | null;
  // The reserve player who took a withdrawn seat.
  subjectName?: string | null;
};

// A profile with no name still reads as a sentence.
const playerName = (details: CopyDetails) => details.actorName?.trim() || "لاعب";
const groupName = (details: CopyDetails) => details.workspaceName?.trim() || "";

const ARABIC_DIGITS = "٠١٢٣٤٥٦٧٨٩";
const arabicNumber = (n: number) =>
  String(n).replace(/[0-9]/g, (d) => ARABIC_DIGITS[Number(d)]);

// Arabic counts: one and two have their own words, three to ten take the
// plural, eleven and up take the singular.
function guestPhrase(n: number): string {
  if (n === 1) return "ضيف";
  if (n === 2) return "ضيفين";
  if (n <= 10) return `${arabicNumber(n)} ضيوف`;
  return `${arabicNumber(n)} ضيف`;
}

// Appended to the organizer's registration push when the tap crossed a
// milestone, so one tap is one push.
const FILL_SUFFIX: Record<number, string> = {
  25: ". ربع المقاعد انحجزت",
  50: ". نص المقاعد انحجزت 🔥",
  75: ". باقي ربع المقاعد ⏳",
  100: " واكتمل العدد 🎉",
};

function registrationBody(
  details: CopyDetails,
  verb: string,
  eventName: string,
): string {
  const suffix = details.fillPct ? FILL_SUFFIX[details.fillPct] ?? "" : "";
  return `${playerName(details)} ${verb} في ${eventName}${suffix}`;
}
