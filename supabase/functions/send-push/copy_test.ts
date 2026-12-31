import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type AwardDetails, copyFor } from "./copy.ts";

Deno.test("payment_submitted copy interpolates the event name", () => {
  const c = copyFor("payment_submitted", "تمرين كرة قدم");
  assertEquals(c, {
    title: "طلب انضمام جديد 🎉",
    body: "وصلك طلب دفع جديد لـ تمرين كرة قدم. راجعه وأكّده 👍",
  });
});

Deno.test("payment_confirmed copy interpolates the event name", () => {
  const c = copyFor("payment_confirmed", "تمرين كرة قدم");
  assertEquals(c, {
    title: "قطتك وصلت 💵",
    body: "أكد المشرف قطتك لـ تمرين كرة قدم وأمورك طيبة",
  });
});

Deno.test("payment_rejected copy interpolates the event name", () => {
  const c = copyFor("payment_rejected", "تمرين كرة قدم");
  assertEquals(c, {
    title: "القطة ما وصلت",
    body: "المشرف ما استلم قطتك لـ تمرين كرة قدم. مكانك محفوظ، افتح التمرين لدفع القطة مجددًا.",
  });
});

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

Deno.test("payment_reminder copy interpolates the event name", () => {
  const c = copyFor("payment_reminder", "تمرين الخميس");
  assertEquals(c, {
    title: "تذكير بالقطة 💸",
    body: "المشرف يذكّرك بقطة تمرين الخميس. سدّدها قبل الموعد 🙏",
  });
});

Deno.test("payment_reminder after the exercise does not ask for it before", () => {
  const c = copyFor("payment_reminder", "تمرين الخميس", { eventEnded: true });
  assertEquals(c, {
    title: "تذكير بالقطة 💸",
    body: "انتهى تمرين الخميس وباقي قطتك. افتح الموعد وسدّدها 🙏",
  });
});

Deno.test("registration_reminder copy interpolates the event name", () => {
  const c = copyFor("registration_reminder", "تمرين الخميس");
  assertEquals(c, {
    title: "باقي مكانك ⚽",
    body: "باقي ما سجّلت في تمرين الخميس، احجز مكانك قبل ما تكتمل المقاعد.",
  });
});

Deno.test("payment_declared copy interpolates the event name", () => {
  const c = copyFor("payment_declared", "تمرين كرة قدم");
  assertEquals(c, {
    title: "قطة بانتظار تأكيدك 💸",
    body: "لاعب يقول إنه حوّل قطة تمرين كرة قدم. راجعها وأكّدها 👍",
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

Deno.test("member_declined copy interpolates the event name", () => {
  const c = copyFor("member_declined", "تمرين الخميس");
  assertEquals(c, {
    title: "اعتذر لاعب 🏳️",
    body: "اعتذر أحد اللاعبين عن تمرين الخميس، افتح التمرين لمراجعة القائمة.",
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

Deno.test("registration_reacted copy names the exercise", () => {
  assertEquals(copyFor("registration_reacted", "تمرين الخميس"), {
    title: "تفاعلوا مع تسجيلك 👏",
    body: "وصلك تفاعل على تسجيلك في تمرين الخميس",
  });
});

Deno.test("lineup thought copy names the exercise and has no em dash", () => {
  assertEquals(copyFor("lineup_thought_reacted", "تمرين الخميس"), {
    title: "تفاعلوا مع خاطرتك 🔥",
    body: "وصلك تفاعل على خاطرتك في تشكيلة تمرين الخميس",
  });
  assertEquals(copyFor("lineup_thought_replied", "تمرين الخميس"), {
    title: "رد على خاطرتك 💬",
    body: "وصلك رد على خاطرتك في تشكيلة تمرين الخميس",
  });
});

Deno.test("payment_paid copy interpolates the event name", () => {
  const c = copyFor("payment_paid", "تمرين كرة قدم");
  assertEquals(c, {
    title: "وصلت قطة بالبطاقة 💳",
    body: "لاعب دفع قطة تمرين كرة قدم بالبطاقة وتأكد مقعده تلقائيًا.",
  });
});
Deno.test("refund_issued copy interpolates the event name", () => {
  const c = copyFor("refund_issued", "تمرين كرة قدم");
  assertEquals(c, {
    title: "رجعت لك قطتك 💳",
    body: "استرجعنا قطة تمرين كرة قدم إلى بطاقتك. تصل خلال أيام قليلة حسب بنكك.",
  });
});

Deno.test("member_registered alone names the player", () => {
  assertEquals(
    copyFor("member_registered", "تمرين الخميس", { actorName: "فهد", guestCount: 0 }),
    { title: "تسجيل جديد ⚽", body: "فهد سجّل في تمرين الخميس" },
  );
});

Deno.test("member_registered with guests counts them in Arabic", () => {
  const body = (n: number) =>
    copyFor("member_registered", "تمرين الخميس", { actorName: "فهد", guestCount: n })!.body;
  assertEquals(body(1), "فهد سجّل ومعه ضيف في تمرين الخميس");
  assertEquals(body(2), "فهد سجّل ومعه ضيفين في تمرين الخميس");
  assertEquals(body(3), "فهد سجّل ومعه ٣ ضيوف في تمرين الخميس");
  assertEquals(body(10), "فهد سجّل ومعه ١٠ ضيوف في تمرين الخميس");
  assertEquals(body(11), "فهد سجّل ومعه ١١ ضيف في تمرين الخميس");
});

Deno.test("member_added_guests reads as guests only", () => {
  assertEquals(
    copyFor("member_added_guests", "تمرين الخميس", { actorName: "فهد", guestCount: 2 }),
    { title: "تسجيل جديد ⚽", body: "فهد سجّل ضيفين في تمرين الخميس" },
  );
});

Deno.test("a crossed milestone is appended to the registration", () => {
  const body = (pct: number) =>
    copyFor("member_registered", "تمرين الخميس", {
      actorName: "فهد",
      guestCount: 0,
      fillPct: pct,
    })!.body;
  assertEquals(body(25), "فهد سجّل في تمرين الخميس. ربع المقاعد انحجزت");
  assertEquals(body(50), "فهد سجّل في تمرين الخميس. نص المقاعد انحجزت 🔥");
  assertEquals(body(75), "فهد سجّل في تمرين الخميس. باقي ربع المقاعد ⏳");
  assertEquals(body(100), "فهد سجّل في تمرين الخميس واكتمل العدد 🎉");
});

Deno.test("a missing name falls back to لاعب", () => {
  for (const actorName of [null, undefined, "", "   "]) {
    assertEquals(
      copyFor("member_registered", "تمرين الخميس", { actorName, guestCount: 0 })!.body,
      "لاعب سجّل في تمرين الخميس",
    );
  }
});

Deno.test("existing types ignore the details argument", () => {
  assertEquals(
    copyFor("event_fill_50", "تمرين الخميس", { actorName: "فهد", fillPct: 50 }),
    copyFor("event_fill_50", "تمرين الخميس"),
  );
});

Deno.test("registration copy has no em dash", () => {
  const all = [
    copyFor("member_registered", "x", { actorName: "فهد", guestCount: 3, fillPct: 75 })!,
    copyFor("member_added_guests", "x", { actorName: "فهد", guestCount: 12, fillPct: 100 })!,
    // The reserve and group-join kinds, named and unnamed.
    ...[
      "member_waitlisted",
      "waitlist_left",
      "workspace_join_requested",
      "workspace_join_accepted",
    ].flatMap((type) => [
      copyFor(type, "x", { actorName: "فهد", workspaceName: "شباب الخميس" })!,
      copyFor(type, "x")!,
    ]),
  ];
  for (const c of all) {
    assertEquals(c.title.includes("—") || c.body.includes("—"), false);
  }
});

Deno.test("member_waitlisted names the player who took a reserve place", () => {
  assertEquals(
    copyFor("member_waitlisted", "تمرين الخميس", { actorName: "فهد" }),
    { title: "احتياط جديد 🕒", body: "فهد سجّل احتياط في تمرين الخميس" },
  );
});

Deno.test("waitlist_left names the player and says it was the reserve", () => {
  assertEquals(
    copyFor("waitlist_left", "تمرين الخميس", { actorName: "فهد" }),
    { title: "اعتذار من الاحتياط", body: "فهد اعتذر عن تمرين الخميس، وكان في الاحتياط." },
  );
});

Deno.test("the reserve kinds fall back to لاعب without a name", () => {
  for (const actorName of [null, undefined, "", "   "]) {
    assertEquals(
      copyFor("member_waitlisted", "تمرين الخميس", { actorName })!.body,
      "لاعب سجّل احتياط في تمرين الخميس",
    );
    assertEquals(
      copyFor("waitlist_left", "تمرين الخميس", { actorName })!.body,
      "لاعب اعتذر عن تمرين الخميس، وكان في الاحتياط.",
    );
  }
});

Deno.test("workspace_join_requested names who asked and the group", () => {
  assertEquals(
    copyFor("workspace_join_requested", "", { actorName: "فهد", workspaceName: "شباب الخميس" }),
    { title: "طلب انضمام 🙋", body: "فهد يبغى ينضم لـ شباب الخميس. ادخل ورد عليه." },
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

Deno.test("workspace_join_requested falls back for a missing name or group", () => {
  assertEquals(
    copyFor("workspace_join_requested", "", { actorName: "  ", workspaceName: "شباب الخميس" })!.body,
    "لاعب جديد يبغى ينضم لـ شباب الخميس. ادخل ورد عليه.",
  );
  assertEquals(
    copyFor("workspace_join_requested", "", { actorName: "فهد", workspaceName: null })!.body,
    "فهد يبغى ينضم لمجموعتك. ادخل ورد عليه.",
  );
  assertEquals(
    copyFor("workspace_join_requested", "")!.body,
    "لاعب جديد يبغى ينضم لمجموعتك. ادخل ورد عليه.",
  );
});

Deno.test("workspace_join_accepted welcomes the requester into the group", () => {
  assertEquals(
    copyFor("workspace_join_accepted", "تمرين الخميس", {
      actorName: "نايف",
      workspaceName: "شباب الخميس",
    }),
    { title: "حيّاك معنا 🎉", body: "قُبل طلبك في شباب الخميس. سجّل في التمرين الجاي." },
  );
  assertEquals(
    copyFor("workspace_join_accepted", "", { workspaceName: "  " })!.body,
    "قُبل طلبك في المجموعة. سجّل في التمرين الجاي.",
  );
});

Deno.test("added_to_event names the organizer and the event", () => {
  const c = copyFor("added_to_event", "تمرين الخميس", { actorName: "نايف" });
  assertEquals(c, { title: "دعوة جديدة ⚽", body: "نايف أضافك إلى «تمرين الخميس». سجّل مكانك 👍" });
});

Deno.test("added_to_event falls back when the organizer has no name", () => {
  const c = copyFor("added_to_event", "تمرين الخميس", { actorName: "  " });
  assertEquals(c?.body, "المشرف أضافك إلى «تمرين الخميس». سجّل مكانك 👍");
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
  assertEquals(copyFor("match_award_cheered", "الخميس"), {
    title: "الفريق يهنّيك 👏", body: "وصلتك تهاني على رجل المباراة في الخميس.",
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

// 20261217100000: the four roster pushes Faris's PR left out.

Deno.test("member_declined names the member and who took the seat", () => {
  const plain = copyFor("member_declined", "تمرين الخميس", { actorName: "أحمد" });
  assertEquals(plain?.body, "أحمد اعتذر عن تمرين الخميس.");
  const swapped = copyFor("member_declined", "تمرين الخميس", {
    actorName: "أحمد",
    subjectName: "سالم",
  });
  assertEquals(swapped?.body, "أحمد اعتذر عن تمرين الخميس، ودخل مكانه سالم من الاحتياط.");
});

Deno.test("member_declined without an actor keeps the old wording", () => {
  const c = copyFor("member_declined", "تمرين الخميس", {});
  assertEquals(c?.body, "اعتذر أحد اللاعبين عن تمرين الخميس، افتح التمرين لمراجعة القائمة.");
});

Deno.test("member_joined_workspace names the player and the group", () => {
  const c = copyFor("member_joined_workspace", "", { actorName: "فهد", workspaceName: "شباب الحي" });
  assertEquals(c?.title, "عضو جديد 👋");
  assertEquals(c?.body, "فهد انضم إلى شباب الحي.");
  const noGroup = copyFor("member_joined_workspace", "", { actorName: "فهد" });
  assertEquals(noGroup?.body, "فهد انضم إلى مجموعتك.");
});

// 20261231130000: the vote waits until its nominees have a card and a place.

Deno.test("match_award_nominated says exactly what he is missing", () => {
  const body = (award?: AwardDetails) => copyFor("match_award_nominated", "تمرين الخميس", { award })!.body;
  assertEquals(copyFor("match_award_nominated", "تمرين الخميس", { award: { needsCard: true, needsPlace: true } }), {
    title: "أنت مرشّح لرجل المباراة 🏆",
    body: "رشّحك المشرف في تمرين الخميس. ادخل وعبّ الناقص: بطاقتك ومنطقتك. معك ربع ساعة قبل ما ينزل التصويت.",
  });
  assertEquals(
    body({ needsCard: true, needsPlace: false }),
    "رشّحك المشرف في تمرين الخميس. ادخل وسوّ بطاقتك. معك ربع ساعة قبل ما ينزل التصويت.",
  );
  assertEquals(
    body({ needsCard: false, needsPlace: true }),
    "رشّحك المشرف في تمرين الخميس. ادخل وحدّد منطقتك. معك ربع ساعة قبل ما ينزل التصويت.",
  );
  // A row that lost its details still makes sense.
  assertEquals(body(), body({ needsCard: true, needsPlace: true }));
});

Deno.test("match_award_waiting names who the organizer should call", () => {
  const waiting = (award?: AwardDetails) => copyFor("match_award_waiting", "تمرين الخميس", { award })!;
  assertEquals(waiting({ people: [{ name: "فهد", needsCard: true, needsPlace: true }], self: false }), {
    title: "فهد ما كمّل بياناته ⏳",
    body: "باقي بطاقته ومنطقته. كلّمه الآن، تصويت تمرين الخميس ينزل بعد ٥ دقائق حتى لو ما كمّل.",
  });
  assertEquals(
    waiting({ people: [{ name: "فهد", needsCard: true, needsPlace: false }] }).body.split(".")[0],
    "باقي بطاقته",
  );
  assertEquals(
    waiting({ people: [{ name: "فهد", needsCard: false, needsPlace: true }] }).body.split(".")[0],
    "باقي منطقته",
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
