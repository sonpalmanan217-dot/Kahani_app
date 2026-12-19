/// All user-visible copy, English + Hindi.
///
/// ```dart
/// final s = S.of(context);
/// Text(s.continueLabel);
/// Text(s.episodeOf(9, 40));
/// ```
///
/// The language comes from `UserPrefs.language` through [StringsScope]
/// (set up in main.dart). Content titles come from the models
/// (`episode.titleFor(s.lang)`), not from here.
library;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';

class S {
  const S._(this.lang);

  /// 'en' or 'hi'.
  final String lang;

  static const en = S._('en');
  static const hi = S._('hi');

  static S forLang(String lang) => lang == 'hi' ? hi : en;

  /// Current strings. Safe in build and in callbacks.
  static S of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<StringsScope>()?.strings ?? en;

  bool get isHindi => lang == 'hi';
  String _t(String e, String h) => isHindi ? h : e;

  /// Store wording follows the platform (Apple rejects "Play Store" on iPhone).
  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  // ---------------------------------------------------------------- general
  String get appName => _t('Kahani', 'कहानी');
  String get appNameAlt => _t('कहानी', 'Kahani');
  String get tagline => _t('Short video stories', 'छोटी वीडियो कहानियाँ');
  String get back => _t('Back', 'वापस');
  String get close => _t('Close', 'बंद करें');
  String get skip => _t('Skip', 'छोड़ें');
  String get continueLabel => _t('Continue', 'आगे बढ़ें');
  String get cancel => _t('Cancel', 'रद्द करें');
  String get ok => _t('OK', 'ठीक है');
  String get retry => _t('Retry', 'फिर कोशिश करें');
  String get remove => _t('Remove', 'हटाएँ');
  String get clear => _t('Clear', 'मिटाएँ');
  String get open => _t('Open', 'खोलें');
  String get more => _t('More', 'और');
  String get less => _t('Less', 'कम');
  String get or => _t('or', 'या');
  String get somethingWrong => _t('Something went wrong. Please try again.', 'कुछ गड़बड़ हो गई। फिर से कोशिश करें।');
  String get offlineBanner =>
      _t("You're offline. Showing saved stories.", 'आप ऑफ़लाइन हैं। सेव की गई कहानियाँ दिख रही हैं।');
  String get catalogUnavailable => _t('Stories couldn’t load', 'कहानियाँ लोड नहीं हुईं');
  String get checkConnection => _t('Check your connection and try again.', 'इंटरनेट कनेक्शन जाँचें और फिर कोशिश करें।');
  String get emptyCatalogTitle => _t('No stories yet', 'अभी कोई कहानी नहीं');
  String get emptyCatalog => _t('Check back soon for new episodes.', 'नए एपिसोड के लिए थोड़ी देर बाद फिर देखें।');
  String get comingSoon => _t('Coming soon', 'जल्द आ रहा है');

  /// "STEP 1 OF 3"
  String stepOf(int n, int total) => _t('STEP $n OF $total', 'चरण $n / $total');

  // ---------------------------------------------------------------- tabs
  String get tabHome => _t('Home', 'होम');

  /// The reels tab: every story's Part 1 (the reel posted on Instagram).
  String get tabStories => _t('Stories', 'कहानियाँ');
  String get tabMyList => _t('My List', 'मेरी सूची');
  String get tabProfile => _t('Profile', 'प्रोफ़ाइल');

  // ---------------------------------------------------------------- 02 language
  String get chooseLanguageTitle => _t('Choose your language', 'अपनी भाषा चुनें');
  String get chooseLanguageSub => _t('For the app and the stories.', 'ऐप और कहानियों के लिए।');
  String get languageEnglish => 'English';
  String get languageEnglishNote => _t('Default', 'डिफ़ॉल्ट');
  String get languageHindi => 'हिंदी';
  String get languageHindiNote => 'Hindi';
  String get changeLanguageLater =>
      _t('You can change this anytime in Profile.', 'इसे आप कभी भी प्रोफ़ाइल में बदल सकते हैं।');

  // ---------------------------------------------------------------- 03 interests
  String get interestsTitle => _t('What do you love watching?', 'आपको क्या देखना पसंद है?');
  // onboarding (ui pass): one pick is enough now (Hindi stays dormant).
  String get interestsSub => _t("Pick at least one genre.", 'जो पसंद हो चुनें। हम इन्हें पहले दिखाएँगे।');

  /// When more than one pick is needed: "Pick at least 2 genres."
  String interestsSubN(int n) => _t('Pick at least $n genres.', 'कम से कम $n शैलियाँ चुनें।');

  /// "Continue (3)"
  String continueSelected(int n) => _t('Continue ($n)', 'आगे बढ़ें ($n)');

  /// "Pick 2 more"
  String pickMore(int n) => _t('Pick $n more', '$n और चुनें');

  /// Nothing picked yet: "Pick a genre" / "Pick 2 genres" ("Pick 1 more"
  /// read as if one was already needed on top).
  String pickGenres(int n) => n <= 1 ? _t('Pick a genre', 'एक शैली चुनें') : _t('Pick $n genres', '$n शैलियाँ चुनें');

  /// Fallback genre names when the catalog has none (content genres carry their own titles).
  String genreName(String id) => switch (id) {
    'mythology' => _t('Mythology', 'पौराणिक'),
    'suspense' => _t('Suspense', 'रहस्य'),
    'romance' => _t('Romance', 'प्रेम कहानियाँ'),
    'facts' => _t('Facts', 'रोचक तथ्य'),
    'news' => _t('Explained', 'जानिए'), // explainers, never current affairs (Play News policy)
    'horror' => _t('Horror', 'डरावनी'),
    'history' => _t('History', 'इतिहास'),
    'motivation' => _t('Motivation', 'प्रेरणा'),
    'devotional' => _t('Devotional', 'भक्ति'),
    _ => id,
  };

  // ---------------------------------------------------------------- 04 login
  String get later => _t('Later', 'बाद में');
  String get loginTitle => _t('Save your stories', 'अपनी कहानियाँ सेव करें');
  String get loginSub => _t(
    'Pick up where you left off and keep Premium on any phone.',
    'जहाँ छोड़ा था वहीं से देखें, और Premium किसी भी फ़ोन पर पाएँ।',
  );
  String get mobileNumber => _t('Mobile number', 'मोबाइल नंबर');
  String get countryCode => '+91';
  String get phoneHint => '98765 43210';

  /// "We'll text you a 4-digit code."
  String otpNote(int digits) => _t("We'll text you a $digits-digit code.", 'हम आपको $digits अंकों का कोड SMS करेंगे।');
  String get sendCode => _t('Send code', 'कोड भेजें');
  String get continueWithGoogle => _t('Continue with Google', 'Google से जारी रखें');
  String get continueWithApple => _t('Continue with Apple', 'Apple से जारी रखें');

  /// Login subtitle when sign-in is Google / Apple only (no phone).
  String get socialLoginSub => _t(
    'Sign in for free or skip this step.',
    'साइन इन करें ताकि आपकी लिस्ट और देखी गई कहानियाँ इस फ़ोन और अगले फ़ोन पर सुरक्षित रहें। मुफ़्त है, और आप इसे छोड़ भी सकते हैं।',
  );
  String get loginBenefitList =>
      _t('Keep your list and progress across phones', 'My List और प्रोग्रेस किसी भी फ़ोन पर');
  String get loginBenefitPremium => _t('Premium stays with your account', 'Premium आपके अकाउंट के साथ रहता है');
  String get loginBenefitPrivate => _t('We never post for you', 'हम आपकी ओर से कभी कुछ पोस्ट नहीं करते');
  String get signInUnavailable => _t(
    "This sign-in option isn't set up yet. Please try later.",
    'यह साइन-इन विकल्प अभी तैयार नहीं है। बाद में कोशिश करें।',
  );
  String get signInFailed => _t(
    "Couldn't sign you in. Check your internet and try again.",
    'साइन इन नहीं हो सका। इंटरनेट जाँचें और फिर कोशिश करें।',
  );

  /// Demo builds (no backend): the sign-in is simulated.
  String get demoSignInNote =>
      _t('Demo build: sign-in is simulated, no real account is used.', 'डेमो: साइन-इन नकली है, कोई असली अकाउंट नहीं।');

  /// Profile subtitle when no e-mail can be shown ("Signed in with Apple").
  String signedInWith(String provider) => _t('Signed in with $provider', '$provider से साइन इन');
  String get termsPrefix => _t('By continuing you agree to our ', 'आगे बढ़कर आप हमारी ');
  String get terms => _t('Terms', 'शर्तों');
  String get and => _t(' and ', ' और ');
  String get privacyPolicy => _t('Privacy Policy', 'प्राइवेसी पॉलिसी');
  String get termsSuffix => _t('.', ' से सहमत हैं।');

  /// Whole sentence (when links are not needed).
  String get termsNotice => '$termsPrefix$terms$and$privacyPolicy$termsSuffix';

  /// The age minimum is part of the terms. No birth date is requested.
  String get consentPrefix => _t('I’m 13 or older and agree to the ', 'मेरी उम्र कम से कम 13 साल है और मैं ');
  String get consentSuffix => _t(
    '. Teens, read both with a parent or guardian.',
    ' से सहमत हूँ। किशोर इन्हें अपने माता-पिता या अभिभावक के साथ पढ़ें।',
  );

  /// Usage sharing is a separate, optional choice in Profile.
  String get consentUsageNote => _t(
    'Optional usage stats and crash reports are off by default. Manage them in Profile.',
    ' इस्तेमाल के आँकड़े और क्रैश रिपोर्ट भेजना शुरू में बंद है। चाहें तो Profile में चालू करें।',
  );
  String get agreeAndContinue => _t('I agree', 'मैं सहमत हूँ');
  String get beforeWatching => _t('Before you watch', 'देखने से पहले');

  /// Whole first-run notice (semantics, tests).
  String get consentNotice => '$consentPrefix$terms$and$privacyPolicy$consentSuffix\n\n${consentUsageNote.trimLeft()}';
  String get enterCode => _t('Enter the code', 'कोड डालें');
  String codeSentTo(String phone) => _t('Code sent to $phone', '$phone पर कोड भेजा गया');
  String get verify => _t('Verify', 'पुष्टि करें');
  String get resendCode => _t('Resend code', 'कोड दोबारा भेजें');
  String resendIn(int sec) => _t('Resend in ${sec}s', '$sec सेकंड में दोबारा भेजें');
  String get changeNumber => _t('Change number', 'नंबर बदलें');
  String get invalidPhone => _t('Enter a valid 10-digit mobile number.', 'सही 10 अंकों का मोबाइल नंबर डालें।');
  String get wrongCode => _t('That code is not right. Try again.', 'यह कोड सही नहीं है। फिर से कोशिश करें।');
  String demoCodeHint(String code) => _t('Demo: use code $code', 'डेमो: कोड $code डालें');
  String get signedIn => _t("You're signed in", 'आप साइन इन हैं');

  // ---------------------------------------------------------------- 05 home
  String get moreStories => _t('More stories', 'और कहानियाँ');

  /// Streak pill: "7 days"
  String streakDays(int n) => _t(n == 1 ? '1 day' : '$n days', '$n दिन');
  String get premium => _t('Premium', 'प्रीमियम');
  String get searchHint => _t('Stories or codes', 'कहानी या कोड');
  String get forYou => _t('For you', 'आपके लिए');
  String get surpriseMe => _t('Surprise me', 'कुछ नया');
  String get storyWheel => _t('Story wheel', 'कहानियों का पहिया');
  String get spinAgain => _t('Spin again', 'फिर घुमाएँ');
  String get todaysPick => _t("TODAY'S PICK", 'आज की पसंद');

  /// "Ep 12"
  String epShort(int n) => _t('Ep $n', 'एपि. $n');
  String get appOnly => _t('App only', 'सिर्फ़ ऐप पर');
  String get appOnlyBadge => _t('APP ONLY', 'सिर्फ़ ऐप पर');

  /// Premium-only (exclusive) series: gold card badge, series page badge,
  /// search subtitle and the note under the series title.
  String get premiumBadge => _t('PREMIUM', 'प्रीमियम');
  String get premiumExclusiveBadge => _t('PREMIUM EXCLUSIVE', 'प्रीमियम एक्सक्लूसिव');
  String get premiumExclusive => _t('Premium exclusive', 'प्रीमियम एक्सक्लूसिव');
  String get exclusiveSeriesNote => _t('Only for Premium members', 'सिर्फ़ प्रीमियम सदस्यों के लिए');
  String get fromInstagramRow => _t('From Instagram', 'Instagram से');
  String get seeAll => _t('See all', 'सभी देखें');

  /// "Code K482"
  String codeLabel(String code) => _t('Code $code', 'कोड $code');
  String get continueWatching => _t('Continue watching', 'आगे देखें');

  /// "40 sec left" / "3 min left"
  String timeLeft(Duration d) {
    if (d.inSeconds < 60) return _t('${d.inSeconds} sec left', '${d.inSeconds} सेकंड बाकी');
    final m = (d.inSeconds / 60).ceil();
    return _t('$m min left', '$m मिनट बाकी');
  }

  String get newEpisodes => _t('New episodes', 'नए एपिसोड');
  String popularIn(String genre) => _t('Popular in $genre', '$genre में लोकप्रिय');

  // ---------------------------------------------------------------- 06 series
  /// Series page: folded watched episodes above the next one.
  String showEarlierEpisodes(int n) =>
      _t(n == 1 ? 'Show 1 earlier episode' : 'Show $n earlier episodes', 'पिछले $n एपिसोड दिखाएँ');
  String get trailerLabel => _t('Trailer', 'ट्रेलर');
  String get seriesNotFound => _t("This series isn't available yet.", 'यह सीरीज़ अभी उपलब्ध नहीं है।');
  String get nothingToDownload =>
      _t('No episodes available to download yet.', 'अभी कोई एपिसोड डाउनलोड के लिए उपलब्ध नहीं है।');

  /// "Trailer · 0:45"
  String trailer(String duration) => _t('Trailer · $duration', 'ट्रेलर · $duration');
  String get newEpDailyBadge => _t('NEW EP DAILY', 'रोज़ नया एपिसोड');
  String episodesCount(int n) => _t(n == 1 ? '1 episode' : '$n episodes', '$n एपिसोड');
  String get minEach => _t('1–2 min each', 'हर एक 1–2 मिनट');

  /// "2.1L views"
  String viewsCount(int n) => _t('${compactCount(n)} views', '${compactCount(n)} व्यूज़');

  /// "Continue episode 9"
  String continueEpisode(int n) => _t('Continue episode $n', 'जारी रखें · एपिसोड $n');
  String playEpisode(int n) => _t('Play episode $n', 'चलाएँ · एपिसोड $n');
  String get myList => _t('My List', 'मेरी सूची');
  String get addedToMyList => _t('Added to My List', 'मेरी सूची में जोड़ा');
  String get removedFromMyList => _t('Removed from My List', 'मेरी सूची से हटाया');
  String get download => _t('Download', 'डाउनलोड');
  String get downloaded => _t('Downloaded', 'डाउनलोड हो गया');
  String get downloading => _t('Downloading…', 'डाउनलोड हो रहा है…');
  String get share => _t('Share', 'शेयर');
  String get episodes => _t('Episodes', 'एपिसोड');
  String get watched => _t('Watched', 'देख लिया');
  String get free => _t('Free', 'फ़्री');
  String get premiumOrAd => _t('Premium or watch 1 ad', 'प्रीमियम या 1 विज्ञापन देखें');
  String get premiumOnlyLabel => _t('Premium', 'प्रीमियम');

  /// "8. Secret of the Chakravyuh"
  String numberedTitle(int n, String title) => '$n. $title';
  String downloadLimit(int n) => _t(
    'Free plan keeps $n downloads. Get Premium for unlimited.',
    'फ़्री प्लान में $n डाउनलोड रख सकते हैं। असीमित के लिए प्रीमियम लें।',
  );
  String get downloadLocked => _t(
    'Unlock this episode first (watch an ad or get Premium), then download it.',
    'पहले यह एपिसोड अनलॉक करें (विज्ञापन देखें या Premium लें), फिर डाउनलोड करें।',
  );

  /// [downloadLimit] / [downloadLocked] for a build without Premium (Android v1).
  String downloadLimitBasic(int n) => _t(
    'You can keep $n downloads. Delete one to download another.',
    'आप $n डाउनलोड रख सकते हैं। नया डाउनलोड करने के लिए एक हटाएँ।',
  );
  String get downloadLockedAd => _t(
    'Unlock this episode first (watch an ad), then download it.',
    'पहले यह एपिसोड अनलॉक करें (विज्ञापन देखें), फिर डाउनलोड करें।',
  );
  String get downloadFailed => _t('Download failed. Check your internet.', 'डाउनलोड नहीं हुआ। इंटरनेट जाँचें।');
  String get downloadNotSupported => _t("This episode can't be downloaded.", 'यह एपिसोड डाउनलोड नहीं हो सकता।');
  String get downloadStarted => _t('Downloading for offline', 'ऑफ़लाइन के लिए डाउनलोड हो रहा है');

  // ---------------------------------------------------------------- 07 player
  String get unlockShort => _t('Unlock', 'अनलॉक करें');
  String get fastForward2x => '2×';
  String get closePlayer => _t('Close player', 'प्लेयर बंद करें');

  /// "Episode 9 of 40"
  String episodeOf(int n, int total) => _t('Episode $n of $total', 'एपिसोड $n / $total');
  String get langToggle => 'EN · हिं';
  String get pause => _t('Pause', 'रोकें');
  String get play => _t('Play', 'चलाएँ');
  String get save => _t('Save', 'सेव');
  String get saved => _t('Saved', 'सेव हुआ');
  String get like => _t('Like', 'पसंद');

  String get liked => _t('Liked', 'पसंद किया');

  /// Like button for screen readers: "Like, 1.2 thousand" (pass
  /// [compactCountSpoken]).
  String likeWithCount(String count) => _t('Like, $count', 'पसंद, $count');

  /// "Part 9 of 40" (player reveal line and paused title line).
  String partOf(int n, int total) => _t('Part $n of $total', 'भाग $n / $total');

  /// Near-end pill: "Next: Part 10".
  String nextPartShort(int n) => _t('Next: Part $n', 'अगला: भाग $n');

  /// The video surface for screen readers ("Story video, double tap to pause").
  String get storyVideo => _t('Story video', 'कहानी का वीडियो');
  String get nextPart => _t('Next part', 'अगला भाग');
  String get previousPart => _t('Previous part', 'पिछला भाग');

  /// Seek bar (a slider for screen readers): "1:02 of 1:34".
  String get playbackPosition => _t('Playback position', 'वीडियो में जगह');
  String timeOf(String pos, String total) => _t('$pos of $total', '$pos / $total');

  /// Once per install, the first time the screen clears.
  String get videoFirstHint => _t('Tap to pause · like, save, share', 'रोकने के लिए टैप करें · पसंद, सेव, शेयर');

  /// The "⋯" sheet on the player / Stories.
  String get moreOptions => _t('More options', 'और विकल्प');
  String get playbackSpeed => _t('Playback speed', 'चलने की रफ़्तार');
  String get cleanView => _t('Clean view', 'साफ़ व्यू');
  String get cleanViewNote =>
      _t('Only the video while it plays. Tap to show controls.', 'चलते समय सिर्फ़ वीडियो। कंट्रोल के लिए टैप करें।');
  String get cleanViewOn => _t('Clean view on · tap to show controls', 'साफ़ व्यू चालू · कंट्रोल के लिए टैप करें');
  String get reportProblem => _t('Report a problem', 'समस्या बताएँ');
  String get reportProblemSubject => _t('Problem with a video', 'वीडियो में समस्या');

  /// Pre-filled first line of the "Report a problem" e-mail.
  String reportProblemBody(String episodeId) => _t(
    'What went wrong (no sound, stuck, wrong video, something offensive)?\nVideo: $episodeId\n',
    'क्या गड़बड़ हुई (आवाज़ नहीं, अटक गया, गलत वीडियो, कुछ आपत्तिजनक)?\nवीडियो: $episodeId\n',
  );

  /// "Swipe up for Episode 10"
  String swipeUpFor(int n) => _t('Swipe up for Episode $n', 'एपिसोड $n के लिए ऊपर स्वाइप करें');
  String get videoError => _t("Couldn't play this video.", 'वीडियो नहीं चल पाया।');

  /// Screen readers: the video is loading (the ring over the story).
  String get videoLoading => _t('Loading', 'लोड हो रहा है');

  /// The error card / Stories error: the whole screen retries on a tap.
  String get videoErrorTapRetry =>
      _t("Couldn't play. Tap to retry.", 'वीडियो नहीं चल पाया। फिर से चलाने के लिए टैप करें।');
  String get videoLocked => _t('This episode is locked for your account.', 'यह एपिसोड आपके अकाउंट के लिए लॉक है।');

  /// Player, right after a purchase while the server hears about it.
  String get activatingPremium => _t('Activating Premium…', 'प्रीमियम चालू हो रहा है…');

  /// Player, right after a rewarded ad while the reward is confirmed.
  String get confirmingUnlock => _t('Confirming your unlock…', 'आपका अनलॉक पक्का हो रहा है…');

  /// Player: the store says Premium, the server has not caught up after ~15 s.
  String get premiumStillActivating => _t(
    'Premium is still activating. Try again in a minute.',
    'प्रीमियम अभी चालू हो रहा है। एक मिनट में फिर कोशिश करें।',
  );

  /// iOS: shown over the blurred video while the screen is recorded/mirrored.
  String get screenCaptureBlocked => _t(
    'Video is hidden while your screen is being recorded or mirrored.',
    'स्क्रीन रिकॉर्ड या मिरर होते समय वीडियो छिपा रहता है।',
  );
  String get allCaughtUp => _t("You're all caught up", 'आपने सब देख लिया');

  /// Caught up on the visible parts of a series that plans more.
  String get morePartsComing => _t('More parts of this story are coming.', 'इस कहानी के और भाग आने वाले हैं।');
  String get backToSeries => _t('Back to series', 'सीरीज़ पर वापस');

  /// "1:05 / 1:48"
  String positionOf(String pos, String total) => '$pos / $total';

  // ---------------------------------------------------------------- 08 next up
  /// "EPISODE 9 COMPLETE"
  String episodeComplete(int n) => _t('EPISODE $n COMPLETE', 'एपिसोड $n पूरा');
  String get findOutNext => _t('Find out in the next episode.', 'अगले एपिसोड में जानिए।');

  /// "UP NEXT · EPISODE 10"
  String upNextEpisode(int n) => _t('UP NEXT · EPISODE $n', 'अगला · एपिसोड $n');

  /// "Playing in 3 sec"
  String playingIn(int sec) => _t('Playing in $sec sec', '$sec सेकंड में शुरू');
  String get playNow => _t('Play now', 'अभी चलाएँ');
  String get lovedItStatus => _t('Loved it? Share it', 'पसंद आई? शेयर करें');
  String get statusTargets => _t('Status, Story or chat · any app', 'स्टेटस, स्टोरी या चैट · किसी भी ऐप पर');
  String get adBadge => _t('AD', 'विज्ञापन');
  String get sponsored => _t('SPONSORED', 'प्रायोजित');

  // ---------------------------------------------------------------- 09 ad break
  String get shortBreakCompact => _t('Short break', 'छोटा सा ब्रेक');
  String get watchAdFree => _t('Watch ad-free', 'बिना विज्ञापन देखें');
  String get shortBreak => _t('Short break · story continues soon', 'छोटा सा ब्रेक · कहानी जल्द जारी रहेगी');

  /// "Skip in 5"
  String skipIn(int sec) => _t('Skip in $sec', '$sec में स्किप');
  String get skipAd => _t('Skip ad', 'विज्ञापन छोड़ें');

  /// "Up next · Episode 10"
  String upNextLower(int n) => _t('Up next · Episode $n', 'अगला · एपिसोड $n');
  String get watchWithoutAds => _t('Watch without ads · Premium', 'बिना विज्ञापन देखें · प्रीमियम');

  // ---------------------------------------------------------------- 10 unlock
  /// "Episode 11 · Ashwatthama's Curse"
  String episodeLine(int n, String title) => _t('Episode $n · $title', 'एपिसोड $n · $title');
  String get unlockTitle => _t('Unlock this episode', 'यह एपिसोड अनलॉक करें');
  String get unlockSub => _t(
    'The story gets intense from here. Choose how to keep watching.',
    'यहाँ से कहानी और रोचक होती है। आगे देखने का तरीका चुनें।',
  );
  String get unlockPremiumSub => _t('This episode is part of Premium.', 'यह एपिसोड प्रीमियम में है।');
  String get unlockExclusiveSub => _t(
    'This series is a Premium exclusive. Get Premium to watch every part.',
    'यह सीरीज़ प्रीमियम एक्सक्लूसिव है। हर भाग देखने के लिए प्रीमियम लें।',
  );
  String get watchShortAd => _t('Watch a short ad', 'एक छोटा विज्ञापन देखें');

  /// "Unlock episode 11 for free"
  String unlockEpisodeFree(int n) => _t('Unlock episode $n for free', 'एपिसोड $n मुफ़्त में अनलॉक करें');

  /// One ad unlocks several parts: "Watch one ad" + "Unlock the next 3 parts for free".
  String get watchOneAd => _t('Watch one ad', 'एक विज्ञापन देखें');
  String unlockNextPartsFree(int n) => _t('Unlock the next $n parts for free', 'अगले $n भाग मुफ़्त में अनलॉक करें');
  String get freeBadge => _t('FREE', 'मुफ़्त');
  String get getPremium => _t('Get Premium', 'प्रीमियम लें');
  String get allEpisodesNoAds => _t('All episodes now · no ads', 'सभी एपिसोड अभी · कोई विज्ञापन नहीं');

  /// "₹199/mo"
  String perMonth(String price) => _t('$price/mo', '$price/माह');

  /// "₹999/yr"
  String perYear(String price) => _t('$price/yr', '$price/साल');
  String get notNow => _t('Not now', 'अभी नहीं');
  String get adNotReady => _t(
    'No ad available right now. Try again in a moment.',
    'अभी कोई विज्ञापन नहीं है। थोड़ी देर में फिर कोशिश करें।',
  );
  String get unlockedToast => _t('Unlocked! Enjoy the episode.', 'अनलॉक हो गया! एपिसोड का मज़ा लें।');

  /// "Unlocked the next 3 parts! Enjoy."
  String unlockedPartsToast(int n) => _t('Unlocked the next $n parts! Enjoy.', 'अगले $n भाग अनलॉक हो गए! मज़ा लें।');
  String get adNotFinished =>
      _t('Watch the full ad to unlock the episode.', 'एपिसोड अनलॉक करने के लिए पूरा विज्ञापन देखें।');

  // ---------------------------------------------------------------- 11 premium
  String get autoRenewNote => _ios
      ? _t(
          'Payment will be charged to your Apple ID account at confirmation of purchase. '
              'The subscription renews automatically unless it is cancelled at least 24 hours before the end of the current period. '
              'Your account will be charged for renewal within 24 hours before the end of the current period. '
              'Manage or cancel any time in your App Store account settings.',
          'खरीदारी कन्फ़र्म होते ही भुगतान आपके Apple ID खाते से होगा। '
              'सब्सक्रिप्शन अपने-आप रिन्यू होता है, जब तक मौजूदा अवधि ख़त्म होने से कम से कम 24 घंटे पहले रद्द न करें। '
              'रिन्यूअल का शुल्क मौजूदा अवधि ख़त्म होने से पहले के 24 घंटों में लिया जाएगा। '
              'App Store की अकाउंट सेटिंग्स में कभी भी बदलें या रद्द करें।',
        )
      : _t(
          'Subscriptions renew automatically unless cancelled at least 24 hours before the period ends. '
              'Payment is charged to your Google Play account. Manage or cancel any time in Google Play › Subscriptions.',
          'सब्सक्रिप्शन अपने-आप रिन्यू होता है, जब तक अवधि ख़त्म होने से कम से कम 24 घंटे पहले रद्द न करें। '
              'भुगतान आपके Google Play खाते से होगा। Google Play › सब्सक्रिप्शन में कभी भी बदलें या रद्द करें।',
        );
  String get priceInStore => _t('Price in store', 'स्टोर में कीमत');
  String get pricesUnavailable => _t("Couldn't load prices from the store.", 'स्टोर से कीमतें लोड नहीं हो पाईं।');
  String get kahaniPremium => _t('KAHANI PREMIUM', 'कहानी प्रीमियम');
  String get premiumHeadline => _t('Every story. No ads.', 'हर कहानी। कोई विज्ञापन नहीं।');

  /// Released parts only: Premium never means early access.
  String get perkAllParts => _t('Watch every released episode', 'हर रिलीज़ एपिसोड देखें');
  String get perkNoAds => _t('Ad-free viewing', 'बिना विज्ञापन देखें');
  String get perkExclusive => _t('Exclusive series', 'एक्सक्लूसिव सीरीज़');

  /// Free viewers can keep a few downloads (FREE_DOWNLOAD_LIMIT): Premium's perk is "unlimited".
  String get perkOffline => _t('Unlimited downloads to watch offline', 'असीमित डाउनलोड, ऑफ़लाइन देखें');
  String get planYearly => _t('Yearly', 'सालाना');
  String get planMonthly => _t('Monthly', 'मासिक');

  /// "Best value · save 58%"
  String bestValueSave(int? percent) => percent == null
      ? _t('Best value', 'सबसे फ़ायदेमंद')
      : _t('Best value · save $percent%', 'सबसे फ़ायदेमंद · $percent% बचत');
  String get flexible => _t('Flexible', 'कभी भी बदलें');

  /// "Start 7-day free trial"
  String startTrial(int days) => _t('Start $days-day free trial', '$days दिन का फ़्री ट्रायल शुरू करें');
  String get subscribe => _t('Subscribe', 'सब्सक्राइब करें');

  /// "Then ₹999/yr. Cancel anytime in Google Play." (App Store on iPhone)
  String thenPrice(String price) => _ios
      ? _t('Then $price. Cancel anytime in App Store settings.', 'फिर $price। App Store सेटिंग्स में कभी भी रद्द करें।')
      : _t('Then $price. Cancel anytime in Google Play.', 'फिर $price। Google Play में कभी भी रद्द करें।');

  /// Shown when the store has not returned a price.
  String get pricePlaceholder => '₹—';
  String get restorePurchases => _t('Restore purchases', 'खरीदारी वापस लाएँ');
  String get premiumUnavailable => _t('Premium is not available yet.', 'प्रीमियम अभी उपलब्ध नहीं है।');
  String get purchaseFailed =>
      _t("Payment didn't go through. Please try again.", 'भुगतान नहीं हो पाया। फिर से कोशिश करें।');
  String get welcomePremium => _t("You're Premium now. Enjoy!", 'अब आप प्रीमियम हैं। आनंद लें!');
  String get nothingToRestore => _t('No purchases to restore.', 'वापस लाने के लिए कोई खरीदारी नहीं।');

  /// Restore could not reach the store (offline / store error): not "nothing to restore".
  String get restoreFailed => _t(
    "Couldn't reach the store. Check your internet and try again.",
    'स्टोर से जुड़ नहीं सके। इंटरनेट जाँचें और फिर कोशिश करें।',
  );

  /// Ask to Buy / bank approval: the purchase is waiting, not failed.
  String get purchasePending => _t(
    'Waiting for approval. Premium starts as soon as the purchase is approved.',
    'मंज़ूरी का इंतज़ार है। खरीदारी मंज़ूर होते ही प्रीमियम शुरू हो जाएगा।',
  );

  /// Premium screen / Profile / delete sheet: open the store's subscription page.
  String get manageSubscription => _t('Manage subscription', 'सब्सक्रिप्शन मैनेज करें');
  String get demoPremiumNote => _t('Demo mode: no real payment.', 'डेमो मोड: कोई असली भुगतान नहीं।');
  String get youArePremium => _t("You're a Premium member", 'आप प्रीमियम सदस्य हैं');

  // ---------------------------------------------------------------- 12 stories (reels tab)
  String get noStoriesYet => _t('No stories yet. Check back soon.', 'अभी कोई कहानी नहीं। जल्द ही फिर देखें।');
  String get swipeForMoreStories => _t('Swipe up for more stories', 'और कहानियों के लिए ऊपर स्वाइप करें');
  String get storiesTitle => _t('Stories', 'कहानियाँ');
  String get search => _t('Search', 'खोजें');

  /// "Ramayan · Episode 1 of 32"
  String seriesEpisodeOf(String series, int n, int total) =>
      _t('$series · Episode $n of $total', '$series · एपिसोड $n / $total');

  /// Stories tab CTA: the next part of the reel's story (or its page).
  String get continueStory => _t('Continue story', 'आगे की कहानी');

  /// "Continue story · Part 2" (wide phones, when the next part is out).
  String continueStoryPart(int n) => _t('Continue story · Part $n', 'आगे की कहानी · भाग $n');

  /// Story bar pill: "Continue · Part 2 ▶" (screen readers hear
  /// [continueStoryPart]).
  String continuePart(int n) => _t('Continue · Part $n', 'आगे देखें · भाग $n');

  /// Story bar pill when the part number does not fit (narrow phones, large
  /// text): "Continue ▶".
  String get continueShort => _t('Continue', 'आगे देखें');

  // ---------------------------------------------------------------- 13 search
  String get recentSearches => _t('Recent searches', 'हाल की खोजें');
  String get searchFieldHint => _t('Story or code', 'कहानियाँ या ऐप कोड खोजें');
  String get appCodeMatch => _t('APP CODE MATCH', 'ऐप कोड मिला');
  String get codeHelp => _t(
    'Saw a code on Instagram? Type it here to jump straight to that episode.',
    'Instagram पर कोड देखा? उसे यहाँ लिखें और सीधे उस एपिसोड पर जाएँ।',
  );
  String get suggestedSearches => _t('Suggested searches', 'सुझाई गई खोजें');
  String get browseGenres => _t('Browse genres', 'शैलियाँ देखें');
  String noResults(String q) => _t('No stories found for "$q"', '"$q" के लिए कोई कहानी नहीं मिली');
  String codeNotFound(String code) => _t('No episode with code $code yet.', 'कोड $code का कोई एपिसोड अभी नहीं है।');
  String get seriesHeader => _t('Series', 'सीरीज़');

  /// "Mahabharat · 1:52 · App only"
  String dotJoin(List<String> parts) => parts.where((p) => p.isNotEmpty).join(' · ');

  // ---------------------------------------------------------------- 14 my list
  String get downloadRemoved => _t('Download removed', 'डाउनलोड हटाया');
  String get clearHistoryConfirm =>
      _t('All watched stories will be removed from history.', 'देखी गई सारी कहानियाँ इतिहास से हट जाएँगी।');
  String get openSeries => _t('Open series', 'सीरीज़ खोलें');
  String get myListTitle => _t('My List', 'मेरी सूची');
  String get tabSaved => _t('Saved', 'सेव की गई');
  String get tabDownloads => _t('Downloads', 'डाउनलोड');
  String get tabHistory => _t('History', 'इतिहास');

  /// "12 episodes · 86 MB · watch offline"
  String downloadsSummary(int episodes, String size) =>
      dotJoin([episodesCount(episodes), size, _t('Watch offline', 'बिना इंटरनेट देखें')]);

  /// "Ep 9 of 40"
  String epOfTotal(int n, int total) => _t('Ep $n of $total', 'एपि. $n / $total');
  String get newEpToday => _t('new ep today', 'आज नया एपिसोड');

  /// "Not started · 24 eps"
  String notStarted(int total) => _t('Not started · $total eps', 'शुरू नहीं किया · $total एपिसोड');

  /// "6 eps downloaded · 41 MB"
  String epsDownloaded(int n, String size) => dotJoin([episodesCount(n), size]);

  /// "Watched 2 hrs ago", "Watched yesterday"...
  String watchedAgo(DateTime at, DateTime now) {
    final d = now.difference(at);
    if (d.inMinutes < 1) return _t('Watched just now', 'अभी देखा');
    if (d.inMinutes < 60) return _t('Watched ${d.inMinutes} min ago', '${d.inMinutes} मिनट पहले देखा');
    if (d.inHours < 24 && now.day == at.day) {
      return _t('Watched ${d.inHours} ${d.inHours == 1 ? 'hr' : 'hrs'} ago', '${d.inHours} घंटे पहले देखा');
    }
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
    if (days <= 1) return _t('Watched yesterday', 'कल देखा');
    return _t('Watched $days days ago', '$days दिन पहले देखा');
  }

  String get emptySaved =>
      _t('Tap the bookmark on any series to save it here.', 'किसी भी सीरीज़ पर बुकमार्क दबाकर उसे यहाँ सेव करें।');
  String get emptyDownloads => _t(
    'Download episodes to watch them without internet.',
    'अभी कोई डाउनलोड नहीं। बिना इंटरनेट देखने के लिए एपिसोड डाउनलोड करें।',
  );
  String get emptyHistory => _t('Nothing watched yet.', 'अभी कुछ नहीं देखा।');
  String get clearHistory => _t('Clear history', 'इतिहास मिटाएँ');
  String get browseStories => _t('Browse stories', 'कहानियाँ देखें');

  // account (ui pass)
  String get resume => _t('Resume', 'जारी रखें');
  String get undo => _t('Undo', 'वापस लें');
  String get swipeHint =>
      _t('Swipe left to remove · long-press for options', 'हटाने के लिए बाएँ स्वाइप करें · विकल्पों के लिए दबाकर रखें');
  String get watchTodaysPick => _t("Watch today's pick", 'आज की पसंद देखें');
  String get emptySavedTitle => _t('Your list is empty', 'आपकी सूची खाली है');
  String get emptyDownloadsTitle => _t('No downloads yet', 'अभी कोई डाउनलोड नहीं');
  String get emptyHistoryTitle => _t('No history yet', 'अभी कोई इतिहास नहीं');
  String get historyToday => _t('Today', 'आज');
  String get historyYesterday => _t('Yesterday', 'कल');
  String get historyEarlier => _t('Earlier', 'पहले');
  String get removeDownloadConfirm => _t(
    'The episodes will be deleted from this phone. You can download them again later.',
    'एपिसोड इस फ़ोन से हट जाएँगे। आप उन्हें बाद में फिर से डाउनलोड कर सकते हैं।',
  );
  String get matchingDevice => _t('Matching device setting', 'डिवाइस सेटिंग के अनुसार');
  String get useDeviceSetting => _t('Use device setting', 'डिवाइस सेटिंग अपनाएँ');

  // ---------------------------------------------------------------- 15 profile
  /// Stand-alone link labels (`terms` is the in-sentence Hindi form).
  String get termsOfUse => _t('Terms of use', 'उपयोग की शर्तें');
  String get termsShort => _t('Terms', 'शर्तें');
  String get privacyShort => _t('Privacy', 'प्राइवेसी');
  String get appearance => _t('Appearance', 'थीम');
  String get signedOut => _t('Signed out', 'साइन आउट हो गया');
  String get couldNotOpen => _t("Couldn't open. Please try again.", 'खोल नहीं सके। फिर से कोशिश करें।');
  String get feedbackSubject => _t('Kahani app — help & feedback', 'कहानी ऐप — मदद और सुझाव');
  String get guest => _t('Guest', 'मेहमान');
  String get signInToSave => _t('Sign in to save your stories', 'अपनी कहानियाँ सेव करने के लिए साइन इन करें');
  String get signIn => _t('Sign in', 'साइन इन करें');
  String get signOut => _t('Sign out', 'साइन आउट');
  String get signOutTitle => _t('Sign out of Kahani?', 'कहानी से साइन आउट करें?');
  String get signOutBody => _t(
    'This removes your downloads, history and unsynced changes from this phone. Sign back in to get your synced list and progress.',
    'इस फ़ोन से आपके डाउनलोड, हिस्ट्री और सिंक न हुए बदलाव हट जाएँगे। अपनी सिंक की हुई लिस्ट और प्रोग्रेस पाने के लिए फिर साइन इन करें।',
  );

  /// Header name when signed in but no name or e-mail is known (Apple
  /// "Hide My Email" without a shared name).
  String get yourAccount => _t('Your account', 'आपका अकाउंट');

  // Delete account (App Store 5.1.1(v), Google Play account deletion policy).
  String get deleteAccount => _t('Delete account', 'अकाउंट डिलीट करें');
  String get deleteAccountTitle => _t('Delete your account?', 'अपना अकाउंट डिलीट करें?');
  String get deleteAccountBody => _t(
    'This permanently deletes your account, saved list, likes and progress. It also removes history and downloads from this phone.',
    'आपका अकाउंट, सेव की हुई लिस्ट, लाइक और प्रोग्रेस हमेशा के लिए मिट जाएँगे। इस फ़ोन से हिस्ट्री और डाउनलोड भी हट जाएँगे।',
  );
  String get accountDeleted => _t('Your account was deleted', 'आपका अकाउंट डिलीट हो गया');

  // Guests (no sign-in) have a server-side guest ID too: they can erase it.
  String get deleteMyData => _t('Delete my data', 'मेरा डेटा डिलीट करें');
  String get deleteMyDataNote =>
      _t('Erase this guest ID and its data from our servers', 'यह मेहमान ID और उसका डेटा हमारे सर्वर से मिटाएँ');
  String get deleteMyDataTitle => _t('Delete your guest data?', 'अपना मेहमान डेटा डिलीट करें?');

  String get deleteMyDataBody => _t(
    'This permanently deletes your guest ID and usage record. It also removes your list, history and downloads from this phone.',
    'आपकी मेहमान ID और इस्तेमाल का रिकॉर्ड हमेशा के लिए मिट जाएँगे। इस फ़ोन से लिस्ट, हिस्ट्री और डाउनलोड भी हट जाएँगे।',
  );

  String get guestDataDeleted => _t('Your guest data was deleted', 'आपका मेहमान डेटा डिलीट हो गया');
  String get deleteMyDataFailed => _t(
    "Couldn't delete your data. Check your internet and try again.",
    'डेटा डिलीट नहीं हो सका। इंटरनेट जाँचें और फिर कोशिश करें।',
  );

  /// Profile footer: a short ID to quote in e-mails (tap copies the full one).
  String supportId(String shortId) => _t('Support ID: $shortId', 'सपोर्ट ID: $shortId');
  String get supportIdCopied => _t('Support ID copied', 'सपोर्ट ID कॉपी हो गई');

  /// Pre-filled first lines of support e-mails (full ID, version, platform).
  String supportMailBody({required String? userId, required String version, required String platform}) =>
      '\n\n—\nSupport ID: ${userId ?? '-'}\nApp: Kahani $version ($platform)';

  // Report an ad (App Review: a way to report inappropriate ads).
  String get reportAd => _t('Report an ad', 'विज्ञापन की शिकायत करें');
  String get reportAdNote => _t('Tell us about an inappropriate ad', 'किसी अनुचित विज्ञापन के बारे में बताएँ');
  String get reportAdSubject => _t('Report an ad', 'विज्ञापन की शिकायत');
  String get reportAdBody => _t(
    'Where did you see the ad (Home, Stories, between parts, before a part)?\nAbout what time?\nWhat was it (advertiser or product)? A screenshot helps.\n',
    'विज्ञापन कहाँ दिखा (Home, Stories, भागों के बीच, भाग से पहले)?\nलगभग किस समय?\nविज्ञापन किसका था? स्क्रीनशॉट से मदद मिलती है।\n',
  );

  // Complaints (IT Rules 2021: Grievance Officer, also on /support and the Terms).
  String get complaints => _t('Complaints', 'शिकायत');
  String get complaintsNote => _t('Write to our Grievance Officer', 'हमारे शिकायत अधिकारी को लिखें');
  String get grievanceSubject => 'Grievance';
  String get deleteAccountFailed => _t(
    "Couldn't delete your account. Check your internet and try again.",
    'अकाउंट डिलीट नहीं हो सका। इंटरनेट जाँचें और फिर कोशिश करें।',
  );
  String get goPremium => _t('Go Premium', 'प्रीमियम लें');
  String get goPremiumSub =>
      _t('No ads · every part · unlimited downloads', 'कोई विज्ञापन नहीं · हर भाग · असीमित डाउनलोड');
  String get tryFree => _t('Try free', 'फ़्री आज़माएँ');

  /// "7-day streak"
  String streakTitle(int n) => _t('$n-day streak', '$n दिन की स्ट्रीक');

  /// "Best: 12 days"
  String bestStreak(int n) => _t('Best: $n ${n == 1 ? 'day' : 'days'}', 'सबसे अच्छी: $n दिन');

  /// Streak card action when today is not watched yet.
  String get watchTodaysStory => _t("Watch today's story", 'आज की कहानी देखें');
  String get streakStart => _t('Watch a story today to start a streak', 'स्ट्रीक शुरू करने के लिए आज एक कहानी देखें');

  /// Monday..Sunday initials.
  List<String> get weekdayInitials =>
      isHindi ? const ['सो', 'मं', 'बु', 'गु', 'शु', 'श', 'र'] : const ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  String get language => _t('Language', 'भाषा');

  /// Name of the current language, shown next to "Language".
  String get currentLanguageName => isHindi ? 'हिंदी' : 'English';
  String get dailyReminder => _t('Daily story reminder', 'रोज़ कहानी का रिमाइंडर');
  String get reminderNote => _t('Every day at 8:00 PM', 'रोज़ रात 8:00 बजे');
  String get autoplayNext => _t('Autoplay next episode', 'अगला एपिसोड अपने-आप चलाएँ');
  String get autoplayNote => _t('Starts after 3 seconds', '3 सेकंड बाद शुरू');
  String get darkMode => _t('Dark mode', 'डार्क मोड');
  String get darkModeNote => _t('Easier on the eyes at night', 'रात में आँखों को आराम');
  String get themeSystem => _t('System', 'सिस्टम');
  String get themeLight => _t('Light', 'लाइट');
  String get themeDark => _t('Dark', 'डार्क');
  String get inviteFriends => _t('Invite friends', 'दोस्तों को बुलाएँ');

  /// Plain sharing: no reward is offered for inviting (App Store 2.3.1).
  String get inviteNote => _t('Share Kahani with friends', 'दोस्तों के साथ कहानी शेयर करें');
  String inviteMessage(String link) => _t(
    "I'm watching short video stories on Kahani. Try it: $link",
    'मैं कहानी ऐप पर छोटी वीडियो कहानियाँ देख रहा/रही हूँ। आप भी देखें: $link',
  );
  String get helpFeedback => _t('Help & feedback', 'मदद और सुझाव');
  String get privacySettings => _t('Privacy settings', 'प्राइवेसी सेटिंग्स');
  String get shareUsageData => _t('Share usage data', 'इस्तेमाल का डेटा शेयर करें');
  String get shareUsageNote => _t('App usage stats and crash reports', 'ऐप इस्तेमाल के आँकड़े और क्रैश रिपोर्ट');
  String get premiumActive => _t('Premium active', 'प्रीमियम चालू है');
  String version(String v) => _t('Version $v', 'वर्ज़न $v');

  // ---------------------------------------------------------------- 16 from insta
  String get fromInstagram => _t('From Instagram', 'Instagram से');
  String get watchedPart1 => _t('You watched Part 1 on Instagram', 'आपने भाग 1 Instagram पर देखा');

  /// "Shakuni's Dice · Part 2"
  String titleWithPart(String title, String part) => part.isEmpty ? title : '$title · $part';

  /// "App code K482"
  String appCode(String code) => _t('App code $code', 'ऐप कोड $code');

  /// "Play Part 2"
  String playPart(String part) => _t('Play $part', '$part चलाएँ');
  String get skipSetupNote => _t('No sign-in needed.', 'साइन इन ज़रूरी नहीं है।');
  String get alsoOnlyOnApp => _t('Also only on the app', 'ये भी सिर्फ़ ऐप पर');
  String get fullSeries => _t('Full series', 'पूरी सीरीज़');

  /// "Part 3 · The Rigged Game"
  String partTitle(String part, String title) => part.isEmpty ? title : '$part · $title';

  /// "Part 3" when the episode has no part label of its own.
  String partN(int n) => _t('Part $n', 'भाग $n');
  String get episodeNotFound => _t("This episode isn't available yet.", 'यह एपिसोड अभी उपलब्ध नहीं है।');

  // "Came from Instagram?" code entry (Interests, Home for new viewers).
  String get cameFromInstagram => _t('Came from Instagram?', 'Instagram से आए हैं?');
  String get enterReelCode => _t('Enter a code or paste a link', 'कोड डालें या लिंक पेस्ट करें');
  String get reelCodeSub => _t(
    "Use a code from the reel, like K482, or paste a Kahani story link.",
    'रील का कोड डालें, जैसे K482, या कहानी का लिंक पेस्ट करें।',
  );
  String get reelCode => _t('Reel code', 'रील कोड');
  String get reelCodeHint => _t('Code or link', 'कोड या लिंक');
  String get openStory => _t('Open the story', 'कहानी खोलें');
  String get notACode =>
      _t('Enter a code like K482 or a Kahani story link.', 'कोड K482 जैसा होता है। जाँचकर फिर डालें।');

  // ---------------------------------------------------------------- 17 share
  String get shareThisStory => _t('Share this story', 'यह कहानी शेयर करें');

  /// "WATCH PART 2 ON"
  String watchPartOn(String part) => _t('WATCH ${part.toUpperCase()} ON', '$part देखें');
  String get watchFullOn => _t('WATCH FULL STORY ON', 'पूरी कहानी देखें');
  String get kahaniApp => _t('Kahani app', 'कहानी ऐप');
  String get captionEditable => _t('Caption (you can edit)', 'कैप्शन (बदल सकते हैं)');

  /// Ready caption with the link.
  String shareCaption(String hook, String link, {String part = ''}) {
    final h = hook.trim();
    final sep = h.isEmpty || RegExp(r'[.?!।]$').hasMatch(h) ? ' ' : '. ';
    final head = h.isEmpty ? '' : '$h$sep';
    return part.isEmpty
        ? _t('${head}Watch the full story free on Kahani: $link', '$headपूरी कहानी कहानी ऐप पर मुफ़्त देखें: $link')
        : _t('${head}Watch $part free on Kahani: $link', '$headकहानी ऐप पर $part मुफ़्त देखें: $link');
  }

  String get clip15s => _t('15s clip', '15 सेकंड क्लिप');
  String get poster => _t('Poster', 'पोस्टर');
  String get whatsappStatus => 'WhatsApp Status';
  String get instagramStory => 'Instagram Story';
  String get whatsappChat => _t('WhatsApp chat', 'WhatsApp चैट');
  String get copyLink => _t('Copy link', 'लिंक कॉपी करें');
  String get linkNote => _t(
    "The link opens this exact episode in the app, or the app store if they don't have it yet.",
    'लिंक ऐप में यही एपिसोड खोलता है, और ऐप न हो तो ऐप स्टोर।',
  );
  String get linkCopied => _t('Link copied', 'लिंक कॉपी हो गया');
  String get shareFailed => _t("Couldn't share. Try again.", 'शेयर नहीं हो पाया। फिर से कोशिश करें।');

  // ---------------------------------------------------------------- redesign v4 (Jump Cut)
  /// Part-numeral kicker over the big "2".
  String get partWord => _t('PART', 'भाग');

  /// Story thread stops: "Part 1 · On Instagram" → "Part 2 · Now".
  String get threadOnInstagram => _t('On Instagram', 'Instagram पर');
  String get threadNow => _t('Now', 'अभी');

  /// Semantics of the Instagram glyph on Part-2 cards.
  String get part1OnInstagram => _t('Part 1 was on Instagram', 'भाग 1 Instagram पर था');

  /// "PART 1 · WATCHED ON INSTAGRAM"
  String watchedOnInstagramKicker(int n) => _t('PART $n · WATCHED ON INSTAGRAM', 'भाग $n · INSTAGRAM पर देखा');

  /// Episode row meta for parts that ran on Instagram.
  String get watchedOnInstagram => _t('On Instagram', 'Instagram पर');

  /// "Parts 3–5 are already here" / "Part 3 is already here"; "3 more parts
  /// are already here" when the [parts] numbers skip (a range would promise
  /// a part this build does not show).
  String partsAlreadyHere(List<int> parts) {
    if (parts.isEmpty) return '';
    final from = parts.first, to = parts.last, n = parts.length;
    if (n == 1) return _t('Part $from is already here', 'भाग $from यहाँ पहले से है');
    final consecutive = [for (var i = 1; i < n; i++) parts[i] - parts[i - 1] == 1].every((x) => x);
    if (consecutive) return _t('Parts $from–$to are already here', 'भाग $from–$to यहाँ पहले से हैं');
    return _t('$n more parts are already here', 'आगे के $n भाग यहाँ पहले से हैं');
  }

  String get readyToPlay => _t('Ready', 'तैयार');
  String get gettingReady => _t('Getting it ready', 'तैयार हो रहा है');

  /// 85 % teaser kicker: "PART 3 · READY"
  String nextPartReady(int n) => _t('PART $n · READY', 'भाग $n · तैयार');
  String get swipeUpShort => _t('Swipe up', 'ऊपर स्वाइप करें');

  /// "1 ad unlocks 3"
  String oneAdUnlocks(int n) => _t('1 ad unlocks $n', '1 विज्ञापन से $n अनलॉक');
  String get appOnlyFromHere => _t('ONLY ON THE APP FROM HERE', 'यहाँ से सिर्फ़ ऐप पर');

  /// After the big number in the Seal Break: "3 parts unlocked".
  String partsUnlocked(int n) => n == 1 ? _t('part unlocked', 'भाग अनलॉक') : _t('parts unlocked', 'भाग अनलॉक');
  String unlockPartN(int n) => _t('Unlock Part $n', 'भाग $n अनलॉक करें');

  /// Added to the label of locked thumbs.
  String get lockedLabel => _t('Locked', 'लॉक');
  String streakDayN(int n) => _t('Day $n', 'दिन $n');
  String streakMilestone(int n) => _t('$n-day streak!', '$n दिन की स्ट्रीक!');
  String daysToFlame(int left, int goal) => left == 1
      ? _t('1 more day to a $goal-day flame', '$goal दिन की लौ के लिए 1 दिन और')
      : _t('$left more days to a $goal-day flame', '$goal दिन की लौ के लिए $left दिन और');
  String get sharedToast =>
      _t('Shared. Friends land right on this part.', 'शेयर हो गया। दोस्त सीधे इसी भाग पर पहुँचेंगे।');
  String get copied => _t('Copied', 'कॉपी हुआ');
  String get remindMe => _t('Remind me', 'याद दिलाएँ');

  /// Genre shelf on Home: "Mythology for you".
  String genreForYou(String genre) => _t('$genre for you', 'आपके लिए $genre');

  /// Soft loading line under skeletons (never a spinner).
  String get gettingStories => _t('Getting tonight\'s stories…', 'आज की कहानियाँ ला रहे हैं…');

  /// Premium yearly plan note: "7 days free, then yearly".
  String trialThenYearly(int days) => _t('$days days free, then yearly', '$days दिन मुफ़्त, फिर सालाना');

  /// "≈₹83/mo" under the yearly price.
  String perMonthApprox(String price) => _t('≈$price/mo', '≈$price/माह');

  /// Unlock sheet thread: the single stop shown for Premium-only parts.
  String get premiumParts => _t('Premium parts', 'प्रीमियम भाग');

  // ---------------------------------------------------------------- account (jump cut)
  /// Yearly plan note when no free trial is confirmed by the store.
  String get billedYearly => _t('Billed once a year', 'साल में एक बार भुगतान');

  /// Note under the Premium CTA when there is no trial: price + how to cancel.
  String renewsAt(String price) => _ios
      ? _t(
          'Renews at $price. Cancel anytime in App Store settings.',
          '$price पर रिन्यू होता है। App Store सेटिंग्स में कभी भी रद्द करें।',
        )
      : _t(
          'Renews at $price. Cancel anytime in Google Play.',
          '$price पर रिन्यू होता है। Google Play में कभी भी रद्द करें।',
        );

  /// Under the downloads storage bar: "3 of 5 free downloads left".
  String freeDownloadsLeft(int left, int total) =>
      _t('$left of $total download slots available', '$total में से $left डाउनलोड बाकी');

  /// Profile streak card aside when the streak is lit today.
  String get streakLitToday => _t('lit for today', 'आज की लौ जल गई');

  // ---------------------------------------------------------------- formatting
  /// 2100000 -> "21L" / "21 लाख"; 12000 -> "12K" / "12 हज़ार"; 950 -> "950".
  String compactCount(int n) {
    String f(double v) => v >= 10 ? v.round().toString() : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
    if (n >= 10000000) return _t('${f(n / 10000000)}Cr', '${f(n / 10000000)} करोड़');
    if (n >= 100000) return _t('${f(n / 100000)}L', '${f(n / 100000)} लाख');
    if (n >= 1000) return _t('${f(n / 1000)}K', '${f(n / 1000)} हज़ार');
    return '$n';
  }

  /// [compactCount] for screen readers: 1200 -> "1.2 thousand" / "1.2 हज़ार",
  /// 2100000 -> "21 lakh" / "21 लाख", 10000000 -> "1 crore" / "1 करोड़".
  String compactCountSpoken(int n) {
    String f(double v) => v >= 10 ? v.round().toString() : v.toStringAsFixed(1).replaceAll(RegExp(r'\.0$'), '');
    if (n >= 10000000) return _t('${f(n / 10000000)} crore', '${f(n / 10000000)} करोड़');
    if (n >= 100000) return _t('${f(n / 100000)} lakh', '${f(n / 100000)} लाख');
    if (n >= 1000) return _t('${f(n / 1000)} thousand', '${f(n / 1000)} हज़ार');
    return '$n';
  }

  /// Bytes -> "86 MB".
  String fileSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).round()} MB';
    return '${(bytes / 1024).round()} KB';
  }
}

/// Provides [S] to the tree. main.dart wraps the app with it, keyed on
/// `UserPrefs.language`, so switching language rebuilds every screen.
class StringsScope extends InheritedWidget {
  const StringsScope({super.key, required this.strings, required super.child});

  final S strings;

  @override
  bool updateShouldNotify(StringsScope oldWidget) => oldWidget.strings.lang != strings.lang;
}
