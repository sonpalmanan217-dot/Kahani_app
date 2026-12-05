/// All on-screen text in one place (Hindi first). Add English later by
/// turning this into a proper l10n file.
class S {
  S._();

  static const home = 'होम';
  static const reels = 'कथाएँ';
  static const search = 'खोजें';
  static const downloads = 'डाउनलोड';
  static const premium = 'प्रीमियम';

  static const tagline = 'पौराणिक कथाएँ, हर दिन एक नई';
  static const todaysStory = 'आज की कहानी';
  static const continueWatching = 'जहाँ छोड़ा था';
  static const comingTomorrow = 'कल की कहानी, आज';
  static const comingTomorrowNote = 'छोटा विज्ञापन देखें और सबसे पहले देखें';
  static const latest = 'नई कहानियाँ';
  static const series = 'शृंखलाएँ';
  static const watch = 'अभी देखें';
  static const watchFromStart = 'भाग 1 से देखें';
  static const episode = 'भाग';
  static const episodes = 'भाग';
  static const minutes = 'मिनट';
  static const seeAll = 'सब देखें';
  static const trending = 'लोग खोज रहे हैं';

  static const searchHint = 'कहानी, देवता या पात्र… (Hinglish भी चलेगा)';
  static const noResults = 'कोई कहानी नहीं मिली';

  static const noDownloadsTitle = 'अभी कुछ डाउनलोड नहीं';
  static const noDownloads = 'कहानी देखते समय "सेव" दबाएँ, फिर बिना इंटरनेट देखें।';
  static String freeSlots(int n) => 'फ़्री में $n और डाउनलोड बाकी';
  static const downloadLimit = 'फ़्री डाउनलोड की सीमा पूरी हुई। प्रीमियम में असीमित डाउनलोड।';
  static const downloadLimitNoPremium = 'डाउनलोड की सीमा पूरी हुई। नया डाउनलोड करने के लिए कोई पुरानी कहानी हटाएँ।';
  static const downloadFailed = 'डाउनलोड नहीं हो पाया, इंटरनेट जाँचें।';
  static const downloaded = 'डाउनलोड हो गया';
  static const save = 'सेव';

  static const offlineBanner = 'इंटरनेट नहीं है। डाउनलोड की गई कहानियाँ देख सकते हैं।';

  static const lockedPremium = 'यह कहानी प्रीमियम में है';
  static const lockedEarly = 'यह कहानी कल सबके लिए आएगी';
  static const watchAdToUnlock = 'छोटा विज्ञापन देखकर अभी देखें';
  static const getPremium = 'प्रीमियम लें';
  static const adNotReady = 'विज्ञापन अभी तैयार नहीं, थोड़ी देर में कोशिश करें।';
  static const early = 'जल्दी';
  static const isNew = 'नया';
  static const ad = 'विज्ञापन';

  static const share = 'शेयर';
  static const fullScreen = 'बड़ा';
  static const nextEpisode = 'अगला भाग';
  static const swipeUp = 'अगली कहानी के लिए ऊपर स्वाइप करें';
  static const videoError = 'वीडियो नहीं चल पाया। इंटरनेट जाँचें।';

  static const premiumTitle = 'कहानी प्रीमियम';
  static const premiumBenefits = [
    'कोई विज्ञापन नहीं',
    'असीमित ऑफ़लाइन डाउनलोड',
    'सिर्फ़ ऐप में आने वाली पूरी शृंखलाएँ',
    'नई कहानी एक दिन पहले',
  ];
  static const restore = 'पुरानी ख़रीद वापस लाएँ';
  static const youArePremium = 'आप प्रीमियम सदस्य हैं 🙏';
  static const demoMode = 'डेमो मोड: अभी असली भुगतान नहीं होगा।';
  static const purchaseFailed = 'भुगतान पूरा नहीं हुआ।';
  static const noCoins = 'कोई कॉइन नहीं। एक दाम, सब कहानियाँ।';

  static String shareText(String title, String link) => 'देखिए "$title", पूरी कहानी ऐप में 🎬\n$link';
}
