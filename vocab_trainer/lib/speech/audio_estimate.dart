// How long making audio takes on Azure's free tier, and how much of its
// monthly allowance it uses: shown before Generate all.

/// About 20 clips a minute on the free tier; each card has two.
const clipsPerMinute = 20;

/// Text-to-speech: about 35 characters per card (prompt and answer).
const charactersPerCard = 35;

/// The free tier's monthly text-to-speech allowance.
const freeTierCharacters = 500000;

/// Making audio for [cards] cards: roughly how many minutes, and what share
/// of the monthly allowance (0 to 1).
({int minutes, double share}) audioEstimate(int cards) => (
  minutes: (cards * 2 / clipsPerMinute).ceil(),
  share: cards * charactersPerCard / freeTierCharacters,
);
