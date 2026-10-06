# Course planner (AI app only)

The agreed design for planning whole courses with Claude, from a goal down to decks. Talked through on 2026-10-05/06; `CLAUDE.md` points here. Like `CLAUDE.md`: if something here needs to change, talk it through first, then update this file. All of it lives in `lib/ai/` (the AI add-on); the plain app never sees it.

## The idea

Three levels, each checked by the user before the next runs:

1. **Goal** (a chat): what you want ("get around Barcelona in 3 weeks", "talk to my grandparents in a year"), your timeframe, your pace, and your experience.
2. **Plan** (the overview): the decks the goal needs, each with a topic, a rough word count and instructions for writing it.
3. **Decks:** the words for every deck, then the audio as you go.

## Screens

- **Navigation bar** at the bottom: Home, Course planner, later Grammar. The AI add-on adds the planner tab; the plain app (only Home) shows no bar.
- **Planner tab** looks like an AI chat. The user's first message should give the goal, timeframe and pace (the screen suggests this); Claude asks for whichever is missing, and for the user's experience if they aren't a beginner. A free-flowing chat, no fixed number of questions.
- **"Create overview" button**: only the user can press it. Claude may suggest pressing it when it thinks it has enough, but can't trigger it (models tend to jump the gun). No essentials checklist (decided against: clutter, and "goal"/"experience" are too fuzzy to tick off).
- **Overview**: once created, the screen splits; the chat drops into a collapsible bottom sheet (chevron to hide/show; collapsed to one line on small phones) and the overview fills the top: title, the course description, pace, and the decks (topic, projected word count, instructions), with an **estimate of cost and time**, broken down per deck if the course is big. Choices: **Keep chatting**, **Regenerate**, **Accept**.
- **Course decks** (after Accept): the overview also drops into the sheet; the decks are listed like the Home screen, first to learn at the top. Each deck: **Generate**, change its word count, edit its instructions, and once made, tap it to see the words. **Generate all** (asks "are you sure?" with the estimated time and cost; turns into **Stop generating** while running). Then **Add to Home screen**, and **Change plan** / **Regenerate**.
- **Home screen**: a course is one tile ("Barcelona · 4 of 8 decks · on track", colour-coded green/amber/red); tapping it opens the course, with its description as an expandable bubble at the top and its decks below. Decks not in a course stay as they are.

## Words first, audio as you go

- Accepting a plan has Claude write the **text** of every deck straight away (seconds and pennies), so the whole course can be reviewed and edited.
- **Audio** (Azure, ~20 clips a minute on the free tier) is made per deck when needed: **Generate** on a deck, or **Generate all** in the background.

## What you already know

- Claude, writing each deck, marks the words it guesses you know (from what you told it in the chat). It's a rough guess; your review calibrates it.
- Each word on the course's deck screens has three choices:
  - **I know this**: removed from the course and not drilled at all (for now); remembered as known, so later decks don't include it.
  - **Practise this**: kept, recorded as a first review graded Hard, so it comes back soon.
  - **Don't know**: kept as a new card.
- Concern for later: an experienced user marking hundreds of words "Practise" gets a wave of reviews in a few weeks; adaptive spreading can come later.
- The guess can be re-run (periodically or on request) as the app learns what you know.
- Later idea (not planned): use anonymised chat data to improve the questions, if the law allows (consent, privacy notice).

## Duplicates

- No word should appear twice, across the course or anything already learned in the app.
- The plan gives each deck its own topic (prevents most overlap).
- Each deck request lists the words you already have in that language, so Claude avoids them (cheap; cached across decks).
- A plain script (no AI) checks every new word against what exists (ignoring capitals, punctuation and the language's own leading articles, so "La cuenta." matches "cuenta"; accents still count) and **leaves duplicates out** altogether: decks are written first to last, so the later deck loses the repeat. The deck shows how many were left out.

## Pace and progress

- **Pace comes first**: "10 words a day" or "15 words, 3 times a week" × the timeframe sets the word budget the plan is designed to (counts are guides, not limits: over or under is fine). The app also predicts the review workload that pace creates.
- **Progress**: a graph of words learned over time with actual, projected and target lines; the Home tile's colour shows on-track status.
- **Off track** (behind or ahead for a while): offer to stretch the deadline, trim lower-priority decks, raise the pace, or have Claude rewrite the plan.

## Effort levels (chosen when planning; Balanced by default)

| Level | Chat and overview | Deck words |
|---|---|---|
| Quick | Sonnet 5.5, effort low | Sonnet 5.5, low |
| Balanced (default) | Opus 5.5, medium | Sonnet 5.5, medium |
| Thorough | Opus 5.5, high | Opus 5.5, medium |
| Research (later) | Thorough + web search | Opus 5.5 |

Haiku stays out of anything that writes language content.

## Data

- **courses**: title, language, the course description (markdown: shown as the bubble, and sent to Claude as context for every deck), goal, timeframe, pace, effort level, status (planning, accepted, active), created_at.
- **course_messages**: the chat, append-only, each turn's content stored exactly as sent or received (Claude's hidden thinking blocks included: current models reject a history whose earlier turns have changed).
- **course_decks**: course, position, title, topic, target words, instructions (editable), status (planned, words ready, generating, ready), and the real deck once made.
- The add-on creates and upgrades its own tables, so the plain app's database has none of them.

## How the requests flow

- **Chat turn**: a fixed system prompt (frozen for the conversation) + every turn so far + the new message → Claude's reply, stored verbatim. The whole conversation is cached, so each turn only pays full price for the new part.
- **Create overview**: the same conversation + "write the course overview now", with a guaranteed format (structured outputs) → the overview as data. Keep chatting just continues; Regenerate appends "write a different version".
- **Deck words** (stage 2): deck-writing rules + the course description + this deck's instructions + the words you already have → word pairs with Claude's known/unknown guesses.
- **Estimates**: Claude's cost from expected tokens × the model's prices (recalibrated from real usage later); audio time from clips ÷ 20 a minute.

## Good questions Claude has asked (for the Thorough level)

A running list of clever questions Claude (Opus) asked in planning chats. Later, the Thorough level's planning instructions can prompt for these, so every user gets them.

- Whether the people you'll be with (e.g. family) have any dietary needs (so the food decks cover them).

## Ideas parked for later

- **Recognition-only cards for culture-specific words** (from testing, 2026-10-06). Dishes and other local things with no real English equivalent (e.g. ajiaco, a Colombian chicken, corn and potato soup that's far more than that sounds) are worth knowing but not worth translating *into* the language: you need to recognise them, not produce them. In translation studies these are called **realia** (or culture-bound terms); in flashcard terms they'd be **recognition cards** (target language → your language), as opposed to the usual **production cards** (your language → target language). Ideas: a card type that's only drilled from the target language into English; a description column for cards that warrant more than a one-line answer; a photo in the Thorough level. Needs a talk-through before building (data model, how the session plays them, how Claude marks them).
- **Overview in the second person** (fixed 2026-10-06): the overview now speaks to you ("You're heading to…"), not about "the learner".
- **Prompt structure, done seriously** (from the Slovenian articles bug, 2026-10-06: Claude added "la" to a language without articles, copying the prompt's French example). Three complementary tools:
  - **A language profile table** built once, carefully (a strong model filling it in, a person checking it): has articles Y/N, writing system, formal/informal "you", plural rules, and so on. Prompts are assembled from templates that include only the instructions each language needs. Prevents errors, and keeps prompts short.
  - **Checks after generation**: cheap rule checks on Claude's output (e.g. no articles in an article-less language), with an automatic rewrite or a flag when one fails.
  - **Evals**: a fixed set of test requests (e.g. one deck per language), run against every prompt change and scored automatically (rules, or a model as judge), so a fix for one language can't quietly break another.

## Stages (each runs on the phone)

1. [x] Navigation bar, the planner chat, Create overview, the overview with estimates (Keep chatting / Regenerate / Accept); saved, nothing generated. How it works: NOTES.md, "Course planner, stage 1".
2. [x] Course decks: every deck's words written on Accept (first to last, carrying on after a restart; Retry on failure); duplicates left out; Edit deck (count, instructions) and Rewrite; tap a deck to see its words and ✕ one. Claude's known/rusty/new guess is saved with each word for stage 4. How it works: NOTES.md, "Course planner, stage 2".
3. [x] Audio and Home: Generate / Generate all (confirmation with time and allowance, Stop); carries on with the screen off (a "Making your course's audio" notification) and after a restart; a deck with audio is a real deck and its words lock in the planner; Add to Home screen puts the course on Home as one tile (decks appear as they're made). How it works: NOTES.md, "Course planner, stage 3".
4. Know / Practise / Don't know, with Claude's pre-ticked guesses.
5. On track: progress graph, colour-coded status, drift detection and re-plan offers.
6. Later: frequency lists on a central server (priority lists per topic: a 3-week plan takes the top 20 direction words, a 6-month plan 40–50 or the whole list); Research effort with web search; a grammar track (structured lessons, with vocab growing in complexity alongside; for now grammar only appears as unlabelled phrase patterns like "me gustaría + noun"); difficulty-weighted word counts (false friends count more, cognates less).
