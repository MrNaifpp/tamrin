import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type AwardDetails, type CopyDetails, copyFor } from "./copy.ts";

// ---------------------------------------------------------------------------
// Somebody is behind these. His name is the title, as iOS makes it, and the
// body is what he did.
// ---------------------------------------------------------------------------

// Each kind about «تمرين الخميس»: what he did, then the title it carries for
// somebody with no name, and who stands in for him.
const GROUP = { workspaceName: "شباب الخميس" };
const PEOPLE: [string, CopyDetails, string, string, string][] = [
  ["member_registered", {}, "سجّل في تمرين الخميس ⚽", "تسجيل جديد", "لاعب"],
  ["member_added_guests", { guestCount: 2 }, "سجّل ضيفين في تمرين الخميس ⚽", "تسجيل جديد", "لاعب"],
  ["member_declined", {}, "اعتذر عن تمرين الخميس 🏳️", "اعتذر لاعب", "لاعب"],
  ["member_waitlisted", {}, "سجّل احتياط في تمرين الخميس 🕒", "احتياط جديد", "لاعب"],
  ["waitlist_left", {}, "اعتذر عن تمرين الخميس، وكان في الاحتياط.", "اعتذار من الاحتياط", "لاعب"],
  ["registration_requested", {}, "يبغى يسجّل في تمرين الخميس 🙋 ادخل ورد عليه.", "طلب تسجيل جديد", "لاعب"],
  ["registration_accepted", {}, "وافق على تسجيلك في تمرين الخميس ✅ نشوفك في الملعب 🏃‍♂️", "قُبل طلبك", "المشرف"],
  ["added_to_event", {}, "أضافك إلى «تمرين الخميس» ⚽ سجّل مكانك 👍", "دعوة جديدة", "المشرف"],
  ["member_joined_workspace", GROUP, "انضم إلى شباب الخميس 👋", "عضو جديد", "لاعب"],
  ["workspace_join_requested", GROUP, "يبغى ينضم لـ شباب الخميس 🙋 ادخل ورد عليه.", "طلب انضمام", "لاعب جديد"],
  ["workspace_join_accepted", GROUP, "وافق على انضمامك لـ شباب الخميس 🎉 سجّل في التمرين الجاي.", "حيّاك معنا", "المشرف"],
  ["payment_submitted", {}, "أرسل طلب دفع لـ تمرين الخميس 🎉 راجعه وأكّده 👍", "طلب انضمام جديد", "لاعب"],
  ["payment_declared", {}, "يقول إنه حوّل قطة تمرين الخميس 💸 راجعها وأكّدها 👍", "قطة بانتظار تأكيدك", "لاعب"],
  ["payment_paid", {}, "دفع قطة تمرين الخميس بالبطاقة 💳 وتأكد مقعده تلقائيًا.", "وصلت قطة بالبطاقة", "لاعب"],
  ["payment_confirmed", {}, "أكّد قطتك لـ تمرين الخميس 💵 وأمورك طيبة", "قطتك وصلت", "المشرف"],
  [
    "payment_rejected",
    {},
    "ما استلم قطتك لـ تمرين الخميس. مكانك محفوظ، افتح التمرين لدفع القطة مجددًا.",
    "القطة ما وصلت",
    "المشرف",
  ],
  ["payment_reminder", {}, "يذكّرك بقطة تمرين الخميس 💸 سدّدها قبل الموعد 🙏", "تذكير بالقطة", "المشرف"],
  ["registration_reacted", {}, "تفاعل مع تسجيلك في تمرين الخميس 👏", "تفاعلوا مع تسجيلك", "لاعب"],
  ["lineup_thought_reacted", {}, "تفاعل مع خاطرتك في تشكيلة تمرين الخميس 🔥", "تفاعلوا مع خاطرتك", "لاعب"],
  ["lineup_thought_replied", {}, "رد على خاطرتك في تشكيلة تمرين الخميس 💬", "رد على خاطرتك", "لاعب"],
  ["match_award_cheered", {}, "يهنّيك على رجل المباراة في تمرين الخميس 👏", "الفريق يهنّيك", "لاعب"],
  [
    "match_award_nominated",
    { award: { needsCard: true, needsPlace: false } },
    "رشّحك لرجل المباراة في تمرين الخميس 🏆 ادخل وسوّ بطاقتك. معك ربع ساعة قبل ما ينزل التصويت.",
    "أنت مرشّح لرجل المباراة",
    "المشرف",
  ],
  [
    "match_award_waiting",
    { award: { people: [{ needsCard: true, needsPlace: false }] } },
    "ما كمّل بياناته ⏳ باقي بطاقته. كلّمه الآن، تصويت تمرين الخميس ينزل بعد ٥ دقائق حتى لو ما كمّل.",
    "مرشّح ما كمّل بياناته",
    "لاعب",
  ],
];

const deed = (type: string, details: CopyDetails) => {
  const copy = copyFor(type, "تمرين الخميس", { actorName: "فهد", ...details })!;
  assertEquals(copy.title, "فهد");
  return copy.body;
};

Deno.test("a push somebody is behind is his name and what he did", () => {
  for (const [type, details, did] of PEOPLE) {
    assertEquals(copyFor(type, "تمرين الخميس", { ...details, actorName: " فهد " }), { title: "فهد", body: did }, type);
  }
});

Deno.test("it still reads when he has no name", () => {
  for (const [type, details, did, title, who] of PEOPLE) {
    for (const actorName of [undefined, null, "", "   "]) {
      assertEquals(copyFor(type, "تمرين الخميس", { ...details, actorName }), { title, body: `${who} ${did}` }, type);
    }
  }
});

Deno.test("none of it has an em dash, a «تم», or a hole in it", () => {
  for (const [type, details] of PEOPLE) {
    for (const actorName of ["فهد", null]) {
      for (const more of [details, {}]) {
        const c = copyFor(type, "نهائي الأحد", { ...more, actorName })!;
        for (const text of [c.title, c.body]) {
          assertEquals(/—|undefined|null|\[object|  |(^|\s)تم(\s|$)/.test(text) || text !== text.trim(), false, `${type}: ${text}`);
        }
      }
    }
  }
});

Deno.test("a registration counts the guests it brought, in Arabic", () => {
  const body = (guestCount: number) => deed("member_registered", { guestCount });
  assertEquals(body(0), "سجّل في تمرين الخميس ⚽");
  assertEquals(body(1), "سجّل ومعه ضيف في تمرين الخميس ⚽");
  assertEquals(body(2), "سجّل ومعه ضيفين في تمرين الخميس ⚽");
  assertEquals(body(3), "سجّل ومعه ٣ ضيوف في تمرين الخميس ⚽");
  assertEquals(body(10), "سجّل ومعه ١٠ ضيوف في تمرين الخميس ⚽");
  assertEquals(body(11), "سجّل ومعه ١١ ضيف في تمرين الخميس ⚽");
  assertEquals(deed("member_added_guests", { guestCount: 1 }), "سجّل ضيف في تمرين الخميس ⚽");
  assertEquals(deed("member_added_guests", {}), "سجّل ضيف في تمرين الخميس ⚽");
});

Deno.test("a registration that crossed a milestone says so", () => {
  const body = (fillPct: number) => deed("member_registered", { guestCount: 0, fillPct });
  assertEquals(body(25), "سجّل في تمرين الخميس ⚽ ربع المقاعد انحجزت");
  assertEquals(body(50), "سجّل في تمرين الخميس ⚽ نص المقاعد انحجزت 🔥");
  assertEquals(body(75), "سجّل في تمرين الخميس ⚽ باقي ربع المقاعد ⏳");
  assertEquals(body(100), "سجّل في تمرين الخميس ⚽ واكتمل العدد 🎉");
});

Deno.test("a withdrawal says who took the seat", () => {
  assertEquals(
    deed("member_declined", { subjectName: "سالم" }),
    "اعتذر عن تمرين الخميس 🏳️ ودخل مكانه سالم من الاحتياط.",
  );
  assertEquals(deed("member_declined", { subjectName: " " }), "اعتذر عن تمرين الخميس 🏳️");
});

Deno.test("joining a group reads without the group's name", () => {
  for (const workspaceName of [undefined, null, "  "]) {
    assertEquals(deed("member_joined_workspace", { workspaceName }), "انضم إلى مجموعتك 👋");
    assertEquals(deed("workspace_join_requested", { workspaceName }), "يبغى ينضم لمجموعتك 🙋 ادخل ورد عليه.");
    assertEquals(deed("workspace_join_accepted", { workspaceName }), "وافق على انضمامك للمجموعة 🎉 سجّل في التمرين الجاي.");
  }
});

Deno.test("a share is not asked for before an exercise that is over", () => {
  assertEquals(
    deed("payment_reminder", { eventEnded: true }),
    "يذكّرك بقطة تمرين الخميس 💸 افتح الموعد وسدّدها 🙏",
  );
});

Deno.test("a nominee is told exactly what he is missing", () => {
  const body = (award?: AwardDetails) => deed("match_award_nominated", { award });
  const todo = (award?: AwardDetails) => body(award).match(/🏆 (.*)\. معك/)![1];
  assertEquals(todo({ needsCard: true, needsPlace: true }), "ادخل وعبّ الناقص: بطاقتك ومنطقتك");
  assertEquals(todo({ needsCard: true, needsPlace: false }), "ادخل وسوّ بطاقتك");
  assertEquals(todo({ needsCard: false, needsPlace: true }), "ادخل وحدّد منطقتك");
  // A row that lost its details still makes sense.
  assertEquals(body(), body({ needsCard: true, needsPlace: true }));
});

// The name is for whoever is behind the push. On the app's own it would be a
// slip: who left the seat he was given, or who won before he has looked.
Deno.test("the app's own pushes never say a name", () => {
  const everything: CopyDetails = {
    actorName: "فهد", subjectName: "سالم", workspaceName: "شباب الخميس", guestCount: 2, fillPct: 50,
  };
  for (
    const type of [
      "event_invited", "event_opened", "event_fill_25", "event_fill_50", "event_fill_75", "event_full",
      "event_cancelled", "lineup_published", "registration_reminder", "waitlist_promoted",
      "waitlist_promoted_unpaid", "refund_issued", "match_award_nominate", "match_award_vote",
      "match_award_result", "match_award_won",
    ]
  ) {
    assertEquals(copyFor(type, "تمرين الخميس", everything), copyFor(type, "تمرين الخميس"), type);
  }
});

// ---------------------------------------------------------------------------
// The app's own.
// ---------------------------------------------------------------------------

Deno.test("event_opened copy interpolates the event name", () => {
  const c = copyFor("event_opened", "تمرين الأربعاء");
  assertEquals(c, {
    title: "انفتح التسجيل ⚽",
    body: "انفتح التسجيل لتمرين تمرين الأربعاء. احجز مكانك.",
  });
});

Deno.test("event_invited reads as one sentence with the event name quoted in it", () => {
  const c = copyFor("event_invited", "تمرين الخميس");
  assertEquals(c, {
    title: 'نزل التمرين "تمرين الخميس" ⚽',
    body: "الحق وسجّل.",
  });
});

Deno.test("event_cancelled copy interpolates the event name", () => {
  const c = copyFor("event_cancelled", "تمرين الخميس");
  assertEquals(c, {
    title: "تمرين هذا الأسبوع متخطّى",
    body: "أُلغي تمرين الخميس. افتح التمرين لمعرفة السبب والتفاصيل.",
  });
});

Deno.test("registration_reminder copy interpolates the event name", () => {
  const c = copyFor("registration_reminder", "تمرين الخميس");
  assertEquals(c, {
    title: "باقي مكانك ⚽",
    body: "باقي ما سجّلت في تمرين الخميس، احجز مكانك قبل ما تكتمل المقاعد.",
  });
});

Deno.test("waitlist_promoted copy does not need the event name", () => {
  const c = copyFor("waitlist_promoted", "تمرين الخميس");
  assertEquals(c, {
    title: "لاعب اعتذر، أنت في القائمة✨",
    body: "انضممت من قائمة الانتظار إلى القائمة الرئيسية. جهز عمرك 🏃‍♂️",
  });
});

Deno.test("waitlist_promoted_unpaid copy names the event and asks to pay", () => {
  const c = copyFor("waitlist_promoted_unpaid", "تمرين الخميس");
  assertEquals(c, {
    title: "لاعب اعتذر، أنت في القائمة✨",
    body: "انضممت إلى القائمة الرئيسية في تمرين الخميس. لا تنسَ تدفع القطة 💳",
  });
});

Deno.test("event_fill_25 copy interpolates the event name", () => {
  const c = copyFor("event_fill_25", "تمرين الخميس");
  assertEquals(c, {
    title: "التمرين بدأ يمتلئ ⚽",
    body: "ربع مقاعد تمرين الخميس انحجزت",
  });
});

Deno.test("event_fill_50 copy interpolates the event name", () => {
  const c = copyFor("event_fill_50", "تمرين الخميس");
  assertEquals(c, {
    title: "نص العدد اكتمل 🔥",
    body: "نص مقاعد تمرين الخميس انحجزت",
  });
});

Deno.test("event_fill_75 copy interpolates the event name", () => {
  const c = copyFor("event_fill_75", "تمرين الخميس");
  assertEquals(c, {
    title: "٣ أرباع المقاعد راحت ⏳",
    body: "تمرين الخميس قارب يكتمل. باقي ربع المقاعد.",
  });
});

Deno.test("event_full tells a member with no place that the places are gone", () => {
  const gone = {
    title: "اكتمل العدد 🎉",
    body: "امتلأت مقاعد تمرين الخميس",
  };
  assertEquals(copyFor("event_full", "تمرين الخميس"), gone);
  assertEquals(copyFor("event_full", "تمرين الخميس", { seated: false }), gone);
});

// 20261231140000: the same moment, but he is in it.
Deno.test("event_full tells a member who has a place that it is kept", () => {
  assertEquals(copyFor("event_full", "تمرين الخميس", { seated: true }), {
    title: "اكتمل العدد 🎉",
    body: "مكانك محفوظ في تمرين الخميس. نشوفك في الملعب 🏃‍♂️",
  });
});

Deno.test("only event_full has other words for a member who has a place", () => {
  for (const type of ["event_fill_25", "event_fill_50", "event_fill_75", "event_invited", "payment_reminder"]) {
    assertEquals(copyFor(type, "تمرين الخميس", { seated: true }), copyFor(type, "تمرين الخميس"), type);
  }
});

Deno.test("unknown type returns null", () => {
  assertEquals(copyFor("nope", "x"), null);
});

// 20261231120000: members don't hear about a withdrawal, nor about the man of
// the match's rating. 20261231140000: nobody is reminded of his exercise, nor
// asked to rate. Even a row left in the queue has no words to go out with.
Deno.test("the removed pushes have no copy, whatever the row carries", () => {
  const full = {
    actorName: "أحمد", subjectName: "سالم", workspaceName: "شباب الخميس",
    guestCount: 2, fillPct: 100, seated: true,
  };
  for (
    const type of [
      "match_award_rerate",
      "seat_refilled",
      "seat_reopened",
      "seat_available",
      "event_reminder",
      "rating_momentum",
      "rating_reminder",
    ]
  ) {
    assertEquals(copyFor(type, "تمرين الخميس"), null, type);
    assertEquals(copyFor(type, "تمرين الخميس", full), null, type);
  }
});

Deno.test("lineup_published copy interpolates the event name", () => {
  const c = copyFor("lineup_published", "تمرين الخميس");
  assertEquals(c, {
    title: "نزلت التشكيلة🔥",
    body: "ادخل التطبيق وشف فريقك ومركزك، واكتب خاطرتك عن التشكيلة",
  });
});

Deno.test("refund_issued copy interpolates the event name", () => {
  const c = copyFor("refund_issued", "تمرين كرة قدم");
  assertEquals(c, {
    title: "رجعت لك قطتك 💳",
    body: "استرجعنا قطة تمرين كرة قدم إلى بطاقتك. تصل خلال أيام قليلة حسب بنكك.",
  });
});

Deno.test("existing types ignore the details argument", () => {
  assertEquals(
    copyFor("event_fill_50", "تمرين الخميس", { actorName: "فهد", fillPct: 50 }),
    copyFor("event_fill_50", "تمرين الخميس"),
  );
});

Deno.test("workspace_join_requested reads the same with or without an exercise", () => {
  // event_id is only where the tap lands; the wording is about the group.
  const details = { actorName: "فهد", workspaceName: "شباب الخميس" };
  assertEquals(
    copyFor("workspace_join_requested", "تمرين الخميس", details),
    copyFor("workspace_join_requested", "", details),
  );
});

Deno.test("match award notifications cover nomination, secret voting and results", () => {
  assertEquals(copyFor("match_award_nominate", "الخميس"), {
    title: "من كان نجمها؟ 🏆", body: "انتهى الخميس. رشّح ثلاثة لاعبين لرجل المباراة وخلّ الفريق يختار.",
  });
  assertEquals(copyFor("match_award_vote", "الخميس"), {
    title: "صوّت لرجل المباراة 🏆", body: "وصلت ترشيحات الخميس. اختر نجمك؛ صوتك سرّي والتصويت مفتوح ساعة واحدة.",
  });
  assertEquals(copyFor("match_award_result", "الخميس"), {
    title: "رجل المباراة انكشف 🏆", body: "انتهى تصويت الخميس. افتح وشوف مين طلع.",
  });
  assertEquals(copyFor("match_award_won", "الخميس"), {
    title: "أنت رجل المباراة 🏆", body: "اختارك الفريق نجم الخميس. افتح وشوف بطاقتك.",
  });
});

Deno.test("the pushes about the count carry no em dash and no «تم»", () => {
  for (const type of ["event_invited", "event_fill_25", "event_fill_50", "event_fill_75", "event_full"]) {
    for (const seated of [true, false]) {
      const c = copyFor(type, "نهائي الأحد", { seated })!;
      for (const text of [c.title, c.body]) {
        assertEquals(text.includes("—"), false, `${type}: ${text}`);
        assertEquals(/(^|\s)تم(\s|$)/.test(text), false, `${type}: ${text}`);
      }
    }
  }
});

Deno.test("match_award_waiting names who the organizer should call", () => {
  const waiting = (award?: AwardDetails) => copyFor("match_award_waiting", "تمرين الخميس", { award })!;
  // One of them: his own news. The row names him even before it says who he is.
  assertEquals(waiting({ people: [{ name: "فهد", needsCard: true, needsPlace: true }], self: false }), {
    title: "فهد",
    body: "ما كمّل بياناته ⏳ باقي بطاقته ومنطقته. كلّمه الآن، تصويت تمرين الخميس ينزل بعد ٥ دقائق حتى لو ما كمّل.",
  });
  assertEquals(
    waiting({ people: [{ name: "فهد", needsCard: true, needsPlace: false }] }).body.split(".")[0],
    "ما كمّل بياناته ⏳ باقي بطاقته",
  );
  assertEquals(
    waiting({ people: [{ name: "فهد", needsCard: false, needsPlace: true }] }).body.split(".")[0],
    "ما كمّل بياناته ⏳ باقي منطقته",
  );
  assertEquals(
    waiting({
      people: [
        { name: "فهد", needsCard: true, needsPlace: true },
        { name: "خالد", needsCard: false, needsPlace: true },
        { name: "سالم", needsCard: true, needsPlace: false },
      ],
    }),
    {
      title: "مرشّحين ما كمّلوا بياناتهم ⏳",
      body: "فهد وخالد وسالم ما كمّلوا. كلّمهم الآن، تصويت تمرين الخميس ينزل بعد ٥ دقائق حتى لو ما كمّلوا.",
    },
  );
});

Deno.test("match_award_waiting when the organizer is one of them", () => {
  assertEquals(copyFor("match_award_waiting", "تمرين الخميس", { award: { people: [], self: true } }), {
    title: "باقي بياناتك أنت ⏳",
    body: "أنت من مرشّحي تمرين الخميس وما كمّلت. ادخل وعبّ الناقص، التصويت ينزل بعد ٥ دقائق.",
  });
  assertEquals(
    copyFor("match_award_waiting", "تمرين الخميس", {
      award: { people: [{ name: "فهد", needsCard: true, needsPlace: true }], self: true },
    }),
    {
      title: "أنت وغيرك ما كمّلتوا بياناتكم ⏳",
      body: "ما كمّلت بياناتك، ولا فهد. كمّلها وكلّم الباقي، تصويت تمرين الخميس ينزل بعد ٥ دقائق.",
    },
  );
});

Deno.test("the waiting-vote pushes survive empty details, with no em dash and no «تم»", () => {
  const shapes: (AwardDetails | null | undefined)[] = [
    undefined, null, {}, { people: [] }, { people: [{ name: null }] }, { people: [{ name: " " }], self: true },
    { needsCard: true }, { people: [{ name: "فهد", needsCard: true }, { name: "خالد" }] },
  ];
  for (const type of ["match_award_nominated", "match_award_waiting"]) {
    for (const award of shapes) {
      const c = copyFor(type, "نهائي الأحد", { award })!;
      for (const text of [c.title, c.body]) {
        assertEquals(text.length > 0, true);
        assertEquals(/undefined|null|\[object/.test(text), false, text);
        assertEquals(text.includes("—"), false, text);
        assertEquals(/(^|\s)تم(\s|$)/.test(text), false, text);
      }
    }
  }
});
