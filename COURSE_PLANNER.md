# Course planner (AI app only)

The agreed design for planning whole courses with Claude, from a goal down to decks. Talked through on 2026-10-05/06; `CLAUDE.md` points here. Like `CLAUDE.md`: if something here needs to change, talk it through first, then update this file. The planner lives in `lib/ai/` (the AI add-on); the plain app never sees it. Since stage 3b, **courses themselves are in the core app** (both apps have them: made by hand, imported, or planned here), and so are making audio, progress, marks and pronunciation grading. See CLAUDE.md, "Courses".

## The idea

Three levels, each checked by the user before the next runs:

1. **Goal** (a chat): what you want ("get around Barcelona in 3 weeks", "talk to my grandparents in a year"), your timeframe, your pace, and your experience.
2. **Plan** (the overview): the decks the goal needs, each with a topic, a rough word count and instructions for writing it.
3. **Decks:** the words for every deck, then the audio as you go.

## Screens

- **Navigation bar** at the bottom: Home, Course planner, later Grammar. The bar appears once there's a tab besides Home (Flutter's bar needs two), so the plain app gets it with Grammar.
- **Planner tab** looks like an AI chat. The user's first message should give the goal, timeframe and pace (the screen suggests this); Claude asks for whichever is missing, and for the user's experience if they aren't a beginner. A free-flowing chat, no fixed number of questions.
- **No deadline?** If the user just wants to get better, Claude doesn't push for one: it suggests a **2-week trial course** (longer or shorter if they like), after which they edit the course and tell Claude what worked and what didn't, so the next part fits better (decided 2026-10-07).
- **Keep chatting after an overview**: Claude talks about changes in plain sentences and never writes the overview, description or brief out in the chat (Regenerate shows an updated one). From 2026-10-07 the instructions say so, and each chat message after an overview carries a short note from the app saying the same (on "Agro Business" it had answered "scale it down to 2 weeks" with the whole overview as data, shown raw in the chat). If it still happens, the app treats such a reply as the new overview instead of showing it raw.
- **The title is a list** of the courses in the planner (being planned, accepted but not on Home yet, or being edited), plus New course. **⋮**: New course, Edit title, Edit description, Edit course (accepted, not on Home yet), Claude's brief (once accepted), Stop editing (while editing), Delete course.
- **"Create overview" button**: only the user can press it. Claude may suggest pressing it when it thinks it has enough, but can't trigger it (models tend to jump the gun). No essentials checklist (decided against: clutter, and "goal"/"experience" are too fuzzy to tick off).
- **Overview**: once created, the chat drops into a collapsible panel and the overview fills the screen: title, language, timeframe, pace, end date, **About this course** and **Claude's brief** (each with ⓘ and ✎), the decks, and an **estimate of cost and time**. Choices: **Keep chatting**, **Regenerate**, **Accept**.
  - **About this course** (the description) is for you: 2–4 friendly sentences, shown on the course's screen, never sent to Claude. Editable any time (on Home: ⋮ → Edit description).
  - **Claude's brief** is for Claude: the detail that steers every deck (level, variety, formality, what to include or avoid, specific words). Sent to Anthropic with each deck's request. Editable until Accept; after that, Edit course is how it changes (Claude rewrites it with the plan).
- **After Accept** (still in the planner): the course as Home will show it (the core course view): Claude's writing progress, what it cost, each deck (tap to check its words, mark them, delete any), Generate / Generate all, and **Add to Home screen**, which moves the course to Home and out of the planner.
- **On Home**: the course is one tile, coloured by progress; its screen has Learn (the next words in course order), Review, Generate all, its decks, and ⋮ Edit title / Edit description / **Edit course** / Claude's brief / Pace and decks / Progress / Delete.

## Words first, audio as you go

- Accepting a plan creates the real course (not on Home yet) with an empty deck for each planned deck, and Claude writes every deck's words straight away, as **text-only cards** (seconds and pennies), so the whole course can be reviewed and edited.
- **Audio** (Azure, ~20 clips a minute on the free tier, which is plenty: no need to conserve it) is made per deck: **Generate**, **Generate all**, or **keep the next deck ready** (a setting, on by default: the deck you're on and the next one get their audio in the background). Each card is saved as it's made; Stop keeps what's done.

## What you already know (reworked 2026-10-07)

- Words you know well are left out of the course altogether.
- Claude, writing each deck, marks the words you've **probably met before** as **to practise** (the brief says roughly what share; none for a beginner); the rest are **to learn**. Claude never marks a word "I know this": that's yours to decide.
- If you aren't a beginner, Claude explains this in the chat, and the course description says some words are marked to practise, and why.
- **To practise** words come up when you learn the deck they're in, like the others. Right first time, they're learned there and then: no learning steps (no repeats in 1 and 10 minutes), straight to their first review a few days later, and they count towards your goal. Wrong first time, they're learned like new words. (Before, a Hard answer was recorded up front, which put whole untouched decks up for review at once, counted them as learned straight away, and so made the goal line start high and the course "finish" early.)
- Each card's ⋮ menu (on any deck screen): **I know this** (never drilled, greyed out, counts as learned), **To practise**, **To learn**, Delete. Once a card has been answered in a session, only I know this ↔ Drill it again.
- **More or fewer to practise:** ask Claude in the chat. Before Accept, it goes into the brief; afterwards, through Edit course (also in the planner's ⋮ for a course not on Home yet): the revised plan's decks can be marked `remark`, and on Accept changes Claude re-chooses which of their words not learned yet are to practise (the words stay; your "I know this" marks too).
- Later idea (not planned): use anonymised chat data to improve the questions, if the law allows (consent, privacy notice).

## Duplicates

- No word should appear twice, across the course or anything already learned in the app.
- The plan gives each deck its own topic (prevents most overlap).
- Each deck request lists the words you already have in that language outside the course (cached across decks), and the words already in the course.
- A plain script (no AI) checks every new word against what exists (ignoring capitals, punctuation and the language's own leading articles, so "La cuenta." matches "cuenta"; accents still count) and **leaves duplicates out** altogether: decks are written first to last, so the later deck loses the repeat. The deck shows how many were left out.

## Pace and progress

- **Pace comes first**: "10 words a day" or "15 words, 3 times a week" × the timeframe sets the word budget the plan is designed to (counts are guides, not limits). The overview's weekly pace ÷ 7 becomes the course's daily goal, and its end date the course's.
- **Colours**: purple finished; blue more than 10 words ahead; green at today's goal (up to 10 ahead); amber below today's goal; red more than 3 days' worth behind. Learned = answered at least once, or marked known.
- **Progress graph** (⋮ → Progress): words learned so far, the goal line, and where your actual pace is heading.
- **Off track** (red, after the first week): a pop-up suggests **Edit course** (or changing the pace or end date); "Not now" waits 3 days.

## Edit course (re-planning with your progress)

- **Edit course** (course ⋮ on Home, or offered when off track) brings the course back to the planner (it stays on Home, so you can keep learning) and adds the app's **progress report** to the chat: today's date, the planned and actual pace, words learned (and how many known), days left, answer accuracy over 14 days, each deck's id and state (finished / started / not started), and the current brief. It's sent with your next message, as one turn; the chat shows it as a card.
- The chat **continues the same conversation**, saved on the phone. After days away, the first message pays full price for the whole chat once (a few cents with Opus); it's cached again after that.
- **Update overview** asks for the revised plan with a schema in which each deck says which existing deck it is (`existing_deck_id`, 0 = new), whether to **rewrite** it, and whether to **remark** it (re-choose its words to practise). Rules: finished decks stay as they are; a started deck can have its unlearned words replaced (learned words stay); unstarted decks can be kept, rewritten or dropped (left out); new decks can be added. The revised plan shows each deck as Kept as it is / Kept: words to practise re-chosen / Rewritten / Kept with new words / New deck, and lists dropped decks. The progress report says how many words in each deck are still to practise.
- **Accept changes**: decks renamed, moved, rewritten (in the background), added or dropped (a started deck Claude left out stays, at the end); the new description, pace and end date, with progress counted afresh from today; the course leaves the planner again. **Stop editing** (⋮) abandons it (an unsent progress report is taken back out).

## Effort levels (chosen when planning; Balanced by default)

| Level | Chat and overview | Deck words |
|---|---|---|
| Quick | Sonnet 5.5, effort low | Sonnet 5.5, low |
| Balanced (default) | Opus 5.5, medium | Sonnet 5.5, medium |
| Thorough | Opus 5.5, high | Opus 5.5, medium |
| Research (later) | Thorough + web search | Opus 5.5 |

Haiku stays out of anything that writes language content.

## Data

- **Core** (both apps; see CLAUDE.md, "Data model"): `courses`; `decks.course_id` and `course_position`; text-only cards (empty audio paths); card marks.
- **The planner's own tables** (the plain app's database never has them):
  - **ai_courses**: status (planning, accepted, replanning), effort level, the frozen system prompt, the overview in use (with the brief), the draft while editing, your title before Accept, and the core course it became.
  - **ai_course_messages**: the chat, append-only, each turn's content stored exactly as sent or received (Claude's hidden thinking blocks included: current models reject a history whose earlier turns have changed). Kinds: chat, overview request, overview, progress report.
  - **ai_course_decks**: per planned deck: the real deck it is, title, topic, target words, mix, instructions (editable), status (planned, writing, written, failed, or remark: waiting to re-choose its words to practise), error, cost, duplicates left out.
  - Planner schema version 4 moved every accepted course into the core (its decks attached in order; words not yet voiced became text-only cards with marks from Claude's guesses) and dropped the old word table.

## How the requests flow

- **Chat turn**: a fixed system prompt (frozen for the conversation) + every turn so far (two of yours in a row, i.e. progress report + message, joined into one) + the new message → Claude's reply, stored verbatim.
- **Create overview**: the same conversation + "write the course overview now" (description for you, brief for the deck writer, end date as YYYY-MM-DD), with a guaranteed format → the overview as data. Regenerate appends "write a different version".
- **Update overview** (editing): the same, with the revision rules and schema; saved as a draft until Accept changes.
- **Deck words**: deck-writing rules + ① the brief and your words outside the course (cached) + ② words already in the course (other decks; this deck's learned words when it's rewritten) + ③ this deck (about N cards: its target, less the words kept) → word pairs, each guessed new or practise.
- **Re-choose words to practise** (a deck marked `remark`): the brief + the deck's words not learned or known → the answers to mark to practise.
- **Estimates**: Claude's cost from expected tokens × the model's prices (recalibrated from real usage later); audio time from clips ÷ 20 a minute.

## Good questions Claude has asked (for the Thorough level)

A running list of clever questions Claude (Opus) asked in planning chats, and questions worth adding. Later, the Thorough level's planning instructions can prompt for these, so every user gets them.

- Whether the people you'll be with (e.g. family) have any dietary needs (so the food decks cover them).
- Where you learned the language, when it differs from where you're going (e.g. Spanish learned for Spain, going to Colombia), and whether you'd like the local words and expressions your earlier course likely left out. (Now in every level's instructions.)
- If you've taken a course or an exam in the language, what grade or mark you got (a quick, concrete measure of your level).

### Things Claude may need telling

- Some people will call "to practise" words "known" (e.g. "mark more of them as known"). Claude should check from the context what they mean before assuming they mean "I know this" (never drilled), and ask if it's unclear.
- What it can change when editing a course: fixed 2026-10-07 by putting the list in the progress report (Claude had said it couldn't mark words "to practise" there, because an older course's instructions didn't mention it).

## Ideas parked for later

- **Recognition-only cards for culture-specific words** (from testing, 2026-10-06). Dishes and other local things with no real English equivalent (e.g. ajiaco, a Colombian chicken, corn and potato soup that's far more than that sounds) are worth knowing but not worth translating *into* the language: you need to recognise them, not produce them. In translation studies these are called **realia** (or culture-bound terms); in flashcard terms they'd be **recognition cards** (target language → your language), as opposed to the usual **production cards** (your language → target language). Ideas: a card type that's only drilled from the target language into English; a description column for cards that warrant more than a one-line answer; a photo in the Thorough level. Needs a talk-through before building (data model, how the session plays them, how Claude marks them).
- **Overview in the second person** (fixed 2026-10-06): the overview now speaks to you ("You're heading to…"), not about "the learner".
- **Prompt structure, done seriously** (from the Slovenian articles bug, 2026-10-06: Claude added "la" to a language without articles, copying the prompt's French example). Three complementary tools:
  - **A language profile table** built once, carefully (a strong model filling it in, a person checking it): has articles Y/N, writing system, formal/informal "you", plural rules, and so on. Prompts are assembled from templates that include only the instructions each language needs. Prevents errors, and keeps prompts short.
  - **Checks after generation**: cheap rule checks on Claude's output (e.g. no articles in an article-less language), with an automatic rewrite or a flag when one fails.
  - **Evals**: a fixed set of test requests (e.g. one deck per language), run against every prompt change and scored automatically (rules, or a model as judge), so a fix for one language can't quietly break another.
- **Review reminders**: notifications when reviews are due (the notification permission is already asked for).
- **Rethink "what you already know"** (task for later, 2026-10-07): the "to practise" rework is in (see "What you already know"), but having seen it, the user wants to think again about the overall design: how Claude judges what you know, how those words are marked and introduced, and how they count towards progress. Talk it through before changing it.

## Stages (each runs on the phone)

1. [x] Navigation bar, the planner chat, Create overview, the overview with estimates (Keep chatting / Regenerate / Accept); saved, nothing generated. How it works: NOTES.md, "Course planner, stage 1".
2. [x] Course decks: every deck's words written on Accept (first to last, carrying on after a restart; Retry on failure); duplicates left out; Edit deck (count, instructions) and Rewrite; Claude's known/rusty/new guess saved with each word. NOTES.md, "Course planner, stage 2".
3. [x] Audio and Home: Generate / Generate all (confirmation with time and allowance, Stop); carries on with the screen off and after a restart; Add to Home screen. NOTES.md, "Course planner, stage 3".
3b. [x] Courses move into the core (both apps: make, import, plan); the planner's course list, Edit title, description vs brief; Add to Home moves the course; the course screen (Learn in course order, Generate all, ⋮); notifications permission; pronunciation grading in both apps. NOTES.md, "Courses in both apps".
4. [x] I know this / To practise / To learn, with Claude's guesses pre-ticked (to practise only); known cards greyed out and counted as learned. Reworked 2026-10-07: to-practise words wait for their deck and are learned right first time; re-choosing them through Edit course.
5. [x] On track: colours, progress graph, off-track pop-up, Edit course with the progress report and revised plans; keep the next deck ready.
6. Later: frequency lists on a central server (priority lists per topic: a 3-week plan takes the top 20 direction words, a 6-month plan 40–50 or the whole list); Research effort with web search; a grammar track (structured lessons, with vocab growing in complexity alongside; for now grammar only appears as unlabelled phrase patterns like "me gustaría + noun"); difficulty-weighted word counts (false friends count more, cognates less).
