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
    // To a nominee with no card, or who never said where he is from
    // (20261231130000). The vote is waiting for him, so the words say exactly
    // what to fill in and how long he has.
    case "match_award_nominated": {
      const missing = details.award ?? {};
      const todo = missing.needsCard && !missing.needsPlace
        ? "ادخل وسوّ بطاقتك"
        : missing.needsPlace && !missing.needsCard
        ? "ادخل وحدّد منطقتك"
        : "ادخل وعبّ الناقص: بطاقتك ومنطقتك";
      return {
        title: "أنت مرشّح لرجل المباراة 🏆",
        body: `رشّحك المشرف في ${eventName}. ${todo}. معك ربع ساعة قبل ما ينزل التصويت.`,
      };
    }
    // To the organizer when the quarter of an hour is up: who has not finished,
    // so he can call them. The vote goes out five minutes later either way.
    case "match_award_waiting":
      return waitingCopy(eventName, details.award ?? {});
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
    case "registration_reminder":
      return {
        title: "باقي مكانك ⚽",
        body: `باقي ما سجّلت في ${eventName}، احجز مكانك قبل ما تكتمل المقاعد.`,
      };
    case "payment_reminder":
      return {
        title: "تذكير بالقطة 💸",
        body: details.eventEnded
          ? `انتهى ${eventName} وباقي قطتك. افتح الموعد وسدّدها 🙏`
          : `المشرف يذكّرك بقطة ${eventName}. سدّدها قبل الموعد 🙏`,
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
    // One sentence across the two lines, the name in it: it is what he reads
    // first, and all he needs to decide.
    case "event_invited":
      return {
        title: `نزل التمرين "${eventName}" ⚽`,
        body: "الحق وسجّل.",
      };
    // The three quarters go to members with no place yet, never to one who
    // registered (20261231140000).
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
    // To the whole group, in two voices. A member with a place is told that
    // the exercise he is in is complete and his place is his; to anyone else
    // it is news that the places are gone.
    case "event_full":
      return {
        title: "اكتمل العدد 🎉",
        body: details.seated
          ? `مكانك محفوظ في ${eventName}. نشوفك في الملعب 🏃‍♂️`
          : `امتلأت مقاعد ${eventName}`,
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
    // Seven kinds have no words on purpose, so none of them can go out:
    //   20261231120000  match_award_rerate, seat_refilled, seat_reopened and
    //                   seat_available. A withdrawal is the organizer's
    //                   business alone.
    //   20261231140000  event_reminder, rating_momentum and rating_reminder.
    //                   Nobody is reminded of his exercise, nor asked to rate.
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
  // The exercise is over, so nothing can be asked for "before" it.
  eventEnded?: boolean;
  // The person has a place in the exercise that filled up (event_full).
  seated?: boolean;
  // push_outbox.details, on the two pushes about a vote that is waiting.
  award?: AwardDetails | null;
};

// What a nominee is missing (match_award_nominated), or who has not finished
// (match_award_waiting). `self` is the organizer being one of his own nominees.
type Missing = { needsCard?: boolean; needsPlace?: boolean };
export type AwardDetails = Missing & {
  people?: (Missing & { name?: string | null })[];
  self?: boolean;
};

// A profile with no name still reads as a sentence.
const playerName = (details: CopyDetails) => details.actorName?.trim() || "لاعب";
const groupName = (details: CopyDetails) => details.workspaceName?.trim() || "";

// «فهد», «فهد وخالد», «فهد وخالد وسالم».
const joined = (names: string[]) => names.join(" و");

function waitingCopy(eventName: string, award: AwardDetails): { title: string; body: string } {
  const people = award.people ?? [];
  const names = people.map((person) => person.name?.trim() || "لاعب");
  if (award.self) {
    return names.length === 0
      ? {
        title: "باقي بياناتك أنت ⏳",
        body: `أنت من مرشّحي ${eventName} وما كمّلت. ادخل وعبّ الناقص، التصويت ينزل بعد ٥ دقائق.`,
      }
      : {
        title: "أنت وغيرك ما كمّلتوا بياناتكم ⏳",
        body: `ما كمّلت بياناتك، ولا ${joined(names)}. كمّلها وكلّم الباقي، تصويت ${eventName} ينزل بعد ٥ دقائق.`,
      };
  }
  if (names.length !== 1) {
    return {
      title: "مرشّحين ما كمّلوا بياناتهم ⏳",
      body: `${joined(names) || "بعض المرشّحين"} ما كمّلوا. كلّمهم الآن، تصويت ${eventName} ينزل بعد ٥ دقائق حتى لو ما كمّلوا.`,
    };
  }
  const [{ needsCard, needsPlace }] = people;
  const left = needsCard && !needsPlace
    ? "باقي بطاقته"
    : needsPlace && !needsCard
    ? "باقي منطقته"
    : "باقي بطاقته ومنطقته";
  return {
    title: `${names[0]} ما كمّل بياناته ⏳`,
    body: `${left}. كلّمه الآن، تصويت ${eventName} ينزل بعد ٥ دقائق حتى لو ما كمّل.`,
  };
}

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
