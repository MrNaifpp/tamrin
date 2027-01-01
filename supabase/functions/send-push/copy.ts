// type -> Arabic notification copy. This is the ONLY place push wording lives.
//
// No em dashes in any of it. Arabic joins clauses with «و» or ends them with a
// full stop; the dash is an English habit that reads as a foreign mark here.
//
// There are two kinds of push. Somebody is behind the first: it arrives with
// his picture on it, and iOS writes his name where the title goes. So his name
// is the title, for every phone and browser, and `deedOf` words what he did,
// to be read after it. The rest are the app speaking, and are all in here.
export function copyFor(
  type: string,
  eventName: string,
  details: CopyDetails = {},
): { title: string; body: string } | null {
  const deed = deedOf(type, eventName, details);
  if (deed) {
    // The nominee a vote is waiting for is named in the row itself.
    const name = details.actorName?.trim() || details.award?.people?.[0]?.name?.trim();
    return name
      ? { title: name, body: deed.did }
      : { title: deed.news, body: `${deed.who} ${deed.did}` };
  }

  switch (type) {
    case "match_award_nominate":
      return { title: "من كان نجمها؟ 🏆", body: `انتهى ${eventName}. رشّح ثلاثة لاعبين لرجل المباراة وخلّ الفريق يختار.` };
    case "match_award_vote":
      return { title: "صوّت لرجل المباراة 🏆", body: `وصلت ترشيحات ${eventName}. اختر نجمك؛ صوتك سرّي والتصويت مفتوح ساعة واحدة.` };
    // To the organizer when the quarter of an hour is up and more than one
    // nominee has not finished, or he is one himself: who they are, so he can
    // call them. The vote goes out five minutes later either way.
    case "match_award_waiting":
      return waitingCopy(eventName, details.award ?? {});
    case "match_award_result":
      return { title: "رجل المباراة انكشف 🏆", body: `انتهى تصويت ${eventName}. افتح وشوف مين طلع.` };
    case "match_award_won":
      return { title: "أنت رجل المباراة 🏆", body: `اختارك الفريق نجم ${eventName}. افتح وشوف بطاقتك.` };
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
    case "event_opened":
      return {
        title: "انفتح التسجيل ⚽",
        body: `انفتح التسجيل لتمرين ${eventName}. احجز مكانك.`,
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
    case "event_cancelled":
      return {
        title: "تمرين هذا الأسبوع متخطّى",
        body: `أُلغي ${eventName}. افتح التمرين لمعرفة السبب والتفاصيل.`,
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

// What he did, in words that follow his name. For somebody with no name on his
// profile, `news` is the title and `who` stands in for it. Null for a push
// nobody is behind, whoever its row happens to name.
//
// The emoji closes what he did; what comes after it is the rest of the news,
// or what to do about it.
type Deed = { news: string; who: string; did: string };

function deedOf(type: string, eventName: string, details: CopyDetails): Deed | null {
  const player = (news: string, did: string) => ({ news, who: "لاعب", did });
  const organizer = (news: string, did: string) => ({ news, who: "المشرف", did });
  const group = details.workspaceName?.trim();

  switch (type) {
    // ---- To the organizer, about a player ----
    case "member_registered":
    case "member_added_guests": {
      const guests = details.guestCount ?? 0;
      const who = type === "member_added_guests"
        ? ` ${guestPhrase(guests || 1)}`
        : guests > 0
        ? ` ومعه ${guestPhrase(guests)}`
        : "";
      // The tap that crossed a milestone says so too, so one tap is one push.
      const fill = FILL_NEWS[details.fillPct ?? 0];
      return player("تسجيل جديد", `سجّل${who} في ${eventName} ⚽${fill ? ` ${fill}` : ""}`);
    }
    // With the reserve player who took the seat, when one did.
    case "member_declined": {
      const sub = details.subjectName?.trim();
      return player("اعتذر لاعب", `اعتذر عن ${eventName} 🏳️${sub ? ` ودخل مكانه ${sub} من الاحتياط.` : ""}`);
    }
    // A reserve place is not a seat, so it is not a «تسجيل»: the organizer
    // watches the queue grow without mistaking it for a registration.
    case "member_waitlisted":
      return player("احتياط جديد", `سجّل احتياط في ${eventName} 🕒`);
    // Nobody's seat moved.
    case "waitlist_left":
      return player("اعتذار من الاحتياط", `اعتذر عن ${eventName}، وكان في الاحتياط.`);
    case "registration_requested":
      return player("طلب تسجيل جديد", `يبغى يسجّل في ${eventName} 🙋 ادخل ورد عليه.`);
    case "payment_submitted":
      return player("طلب انضمام جديد", `أرسل طلب دفع لـ ${eventName} 🎉 راجعه وأكّده 👍`);
    case "payment_declared":
      return player("قطة بانتظار تأكيدك", `يقول إنه حوّل قطة ${eventName} 💸 راجعها وأكّدها 👍`);
    case "payment_paid":
      return player("وصلت قطة بالبطاقة", `دفع قطة ${eventName} بالبطاقة 💳 وتأكد مقعده تلقائيًا.`);
    // Joining the group itself. These name the group, not an exercise: the
    // row's event is only where a tap should land. An open group sends the
    // first (20261217100000), and one whose organizer admits people by hand
    // sends the second, about somebody who is not one of its players yet.
    case "member_joined_workspace":
      return player("عضو جديد", `انضم إلى ${group || "مجموعتك"} 👋`);
    case "workspace_join_requested":
      return {
        news: "طلب انضمام",
        who: "لاعب جديد",
        did: `يبغى ينضم ${group ? `لـ ${group}` : "لمجموعتك"} 🙋 ادخل ورد عليه.`,
      };
    // The one nominee the vote is waiting for. Two of them, or the organizer
    // himself, are not one person's news: see waitingCopy.
    case "match_award_waiting": {
      const people = details.award?.people ?? [];
      if (people.length !== 1 || details.award?.self) return null;
      const { needsCard, needsPlace } = people[0];
      const left = needsCard && !needsPlace
        ? "باقي بطاقته"
        : needsPlace && !needsCard
        ? "باقي منطقته"
        : "باقي بطاقته ومنطقته";
      return player(
        "مرشّح ما كمّل بياناته",
        `ما كمّل بياناته ⏳ ${left}. كلّمه الآن، تصويت ${eventName} ينزل بعد ٥ دقائق حتى لو ما كمّل.`,
      );
    }

    // ---- To a player, from the organizer ----
    case "registration_accepted":
      return organizer("قُبل طلبك", `وافق على تسجيلك في ${eventName} ✅ نشوفك في الملعب 🏃‍♂️`);
    case "workspace_join_accepted":
      return organizer(
        "حيّاك معنا",
        `وافق على انضمامك ${group ? `لـ ${group}` : "للمجموعة"} 🎉 سجّل في التمرين الجاي.`,
      );
    // Picked while the event was being created. He is invited, not seated:
    // registering is still his to do.
    case "added_to_event":
      return organizer("دعوة جديدة", `أضافك إلى «${eventName}» ⚽ سجّل مكانك 👍`);
    case "payment_confirmed":
      return organizer("قطتك وصلت", `أكّد قطتك لـ ${eventName} 💵 وأمورك طيبة`);
    case "payment_rejected":
      return organizer(
        "القطة ما وصلت",
        `ما استلم قطتك لـ ${eventName}. مكانك محفوظ، افتح التمرين لدفع القطة مجددًا.`,
      );
    case "payment_reminder":
      return organizer(
        "تذكير بالقطة",
        `يذكّرك بقطة ${eventName} 💸 ${details.eventEnded ? "افتح الموعد وسدّدها" : "سدّدها قبل الموعد"} 🙏`,
      );
    // To a nominee with no card, or who never said where he is from
    // (20261231130000). The vote is waiting for him, so the words say exactly
    // what to fill in and how long he has.
    case "match_award_nominated": {
      const { needsCard, needsPlace } = details.award ?? {};
      const todo = needsCard && !needsPlace
        ? "ادخل وسوّ بطاقتك"
        : needsPlace && !needsCard
        ? "ادخل وحدّد منطقتك"
        : "ادخل وعبّ الناقص: بطاقتك ومنطقتك";
      return organizer(
        "أنت مرشّح لرجل المباراة",
        `رشّحك لرجل المباراة في ${eventName} 🏆 ${todo}. معك ربع ساعة قبل ما ينزل التصويت.`,
      );
    }

    // ---- To a player, from another ----
    // One every ten minutes at most, so this is whoever was first.
    case "registration_reacted":
      return player("تفاعلوا مع تسجيلك", `تفاعل مع تسجيلك في ${eventName} 👏`);
    case "lineup_thought_reacted":
      return player("تفاعلوا مع خاطرتك", `تفاعل مع خاطرتك في تشكيلة ${eventName} 🔥`);
    case "lineup_thought_replied":
      return player("رد على خاطرتك", `رد على خاطرتك في تشكيلة ${eventName} 💬`);
    case "match_award_cheered":
      return player("الفريق يهنّيك", `يهنّيك على رجل المباراة في ${eventName} 👏`);
    default:
      return null;
  }
}

// What the queue row carries beyond its type.
export type CopyDetails = {
  // Whoever is behind the push.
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
  return {
    title: "مرشّحين ما كمّلوا بياناتهم ⏳",
    body: `${joined(names) || "بعض المرشّحين"} ما كمّلوا. كلّمهم الآن، تصويت ${eventName} ينزل بعد ٥ دقائق حتى لو ما كمّلوا.`,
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

const FILL_NEWS: Record<number, string> = {
  25: "ربع المقاعد انحجزت",
  50: "نص المقاعد انحجزت 🔥",
  75: "باقي ربع المقاعد ⏳",
  100: "واكتمل العدد 🎉",
};
