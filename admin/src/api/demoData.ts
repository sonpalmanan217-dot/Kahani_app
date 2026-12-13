import type { AdminRow, Entitlement, Episode, Genre, MediaJob, Profile, Series, Short } from './types';
import { emptyEpisode, emptyShort } from './types';

// Fake, in-memory content for VITE_DEMO=1 previews. Nothing here is real.

const H = 3600_000;
const D = 24 * H;

export function seed(now = Date.now()) {
  const iso = (offsetMs: number) => new Date(now + offsetMs).toISOString();

  const genres: Genre[] = [
    ['mythology', 'पौराणिक', 'Mythology'],
    ['suspense', 'रहस्य', 'Suspense'],
    ['romance', 'प्रेम कहानियाँ', 'Romance'],
    ['facts', 'रोचक तथ्य', 'Facts'],
    ['news', 'जानिए', 'Explained'],
    ['horror', 'डरावनी', 'Horror'],
    ['history', 'इतिहास', 'History'],
    ['motivation', 'प्रेरणा', 'Motivation'],
    ['devotional', 'भक्ति', 'Devotional'],
  ].map(([id, title, title_en], i) => ({ id, title, title_en, art: '', sort_order: i + 1 }));

  const mk = (
    id: string,
    genre: string,
    title: string,
    title_en: string,
    total: number,
    views: number,
    flags: Partial<Series> = {},
  ): Series => ({
    id,
    genre,
    title,
    title_en,
    description: '',
    description_en: '',
    poster_url: '',
    trailer_url: '',
    total_episodes: total,
    app_only: false,
    new_ep_daily: false,
    views,
    tags: [],
    sort_order: 0,
    created_at: iso(-30 * D),
    ...flags,
  });

  const series: Series[] = [
    mk('mahabharat-untold', 'mythology', 'महाभारत की अनकही कथाएँ', 'Untold Tales of the Mahabharat', 40, 2_100_000, {
      app_only: true,
      new_ep_daily: true,
      description: 'कर्ण, कृष्ण और कुरुक्षेत्र की वो कहानियाँ जो कम सुनी गईं।',
      description_en: 'The lesser-heard stories of Karna, Krishna and Kurukshetra.',
      tags: ['karna', 'krishna'],
    }),
    mk('ram-setu', 'mythology', 'राम सेतु का रहस्य', 'The Secret of Ram Setu', 12, 640_000, { new_ep_daily: true }),
    mk('haveli-no-13', 'horror', 'हवेली नंबर 13', 'Haveli No. 13', 20, 910_000, { app_only: true }),
    mk('last-train-shimla', 'suspense', 'शिमला की आख़िरी ट्रेन', 'Last Train to Shimla', 16, 380_000),
    mk('chai-aur-tum', 'romance', 'चाय और तुम', 'Chai Aur Tum', 24, 1_250_000, { new_ep_daily: true }),
    mk('mughal-secrets', 'history', 'मुग़ल दरबार के राज़', 'Secrets of the Mughal Court', 10, 220_000, { exclusive: true }),
  ].map((s, i) => ({ ...s, sort_order: i + 1 }));

  const epTitles: Record<string, [string, string][]> = {
    'mahabharat-untold': [
      ['कर्ण का जन्म', "Karna's Birth"],
      ['कवच और कुंडल', 'The Armour and Earrings'],
      ['द्रोण की परीक्षा', "Drona's Test"],
      ['लाक्षागृह', 'The House of Lac'],
      ['द्रौपदी स्वयंवर', "Draupadi's Swayamvar"],
      ['चौसर का खेल', 'The Game of Dice'],
      ['वनवास', 'The Exile'],
      ['कृष्ण का संदेश', "Krishna's Message"],
      ['कर्ण का अंतिम दान', "Karna's Last Gift"],
      ['अभिमन्यु', 'Abhimanyu'],
    ],
    'ram-setu': [
      ['समुद्र तट पर', 'At the Shore'],
      ['नल और नील', 'Nal and Neel'],
      ['तैरते पत्थर', 'The Floating Stones'],
      ['गिलहरी का योगदान', "The Squirrel's Gift"],
    ],
    'haveli-no-13': [
      ['पहली रात', 'The First Night'],
      ['बंद कमरा', 'The Locked Room'],
      ['आईने में कौन?', 'Who Is in the Mirror?'],
      ['पुरानी डायरी', 'The Old Diary'],
      ['तहख़ाना', 'The Cellar'],
    ],
    'last-train-shimla': [
      ['प्लेटफ़ॉर्म 4', 'Platform 4'],
      ['अजनबी मुसाफ़िर', 'The Stranger'],
      ['सुरंग नंबर 33', 'Tunnel 33'],
    ],
    'chai-aur-tum': [
      ['पहली मुलाक़ात', 'First Meeting'],
      ['बारिश वाली शाम', 'A Rainy Evening'],
      ['अधूरी चिट्ठी', 'The Unfinished Letter'],
      ['कॉलेज कैंटीन', 'College Canteen'],
    ],
    'mughal-secrets': [
      ['दीवान-ए-ख़ास', 'Diwan-i-Khas'],
      ['शाही ख़ज़ाना', 'The Royal Treasury'],
    ],
  };

  const episodes: Episode[] = [];
  let code = 470;
  for (const s of series) {
    epTitles[s.id].forEach(([title, title_en], i) => {
      const n = i + 1;
      const total = epTitles[s.id].length;
      const isLast = n === total;
      const isSecondLast = n === total - 1;
      const withCode = n % 3 === 2;
      const e: Episode = {
        ...emptyEpisode(s.id),
        id: `${s.id}-${String(n).padStart(2, '0')}`,
        episode_number: n,
        title,
        title_en,
        summary: '',
        summary_en: `Episode ${n} of ${s.title_en}.`,
        cliffhanger_en: n % 2 ? 'But who was waiting at the door?' : '',
        app_code: withCode ? `K${code++}` : null,
        part_label: withCode ? 'भाग 2' : '',
        part_label_en: withCode ? 'Part 2' : '',
        instagram_part2: withCode,
        access: n <= 3 ? 'free' : n % 4 === 0 ? 'premium' : 'ad',
        likes: Math.round((s.views / 40) * (1 - i * 0.07)),
        views: Math.round((s.views / 8) * (1 - i * 0.06)),
        duration_sec: 75 + ((n * 13) % 50),
        status: isLast && s.id !== 'mughal-secrets' ? 'pending_review' : 'published',
        publish_at: isLast ? iso(2 * D) : isSecondLast ? iso(10 * H) : iso(-(total - n + 1) * D),
        source: isLast ? 'hermes' : 'admin',
        media_path: isLast ? null : `v/${s.id}-${String(n).padStart(2, '0')}/v1/master.m3u8`,
        media_ver: isLast ? null : 'v1',
        featured: s.id === 'mahabharat-untold' && n === 9,
        created_at: iso(-(total - n + 2) * D),
        updated_at: iso(-(total - n + 1) * D),
      };
      episodes.push(e);
    });
  }
  const pick = episodes.find((e) => e.id === 'chai-aur-tum-02');
  if (pick) pick.todays_pick_date = new Date(now + 5.5 * H).toISOString().slice(0, 10);
  const rejected = episodes.find((e) => e.id === 'mughal-secrets-02');
  if (rejected) rejected.status = 'rejected';

  const shorts: Short[] = [
    ['sh-karna', 'mahabharat-untold', 'mahabharat-untold-09', 'कर्ण का दान', "Karna's Gift", 'published'],
    ['sh-haveli', 'haveli-no-13', 'haveli-no-13-03', 'आईने में कौन?', 'Who Is in the Mirror?', 'published'],
    ['sh-setu', 'ram-setu', 'ram-setu-03', 'तैरते पत्थर', 'Floating Stones', 'published'],
    ['sh-chai', 'chai-aur-tum', null, 'बारिश वाली शाम', 'A Rainy Evening', 'pending_review'],
    ['sh-tunnel', 'last-train-shimla', 'last-train-shimla-03', 'सुरंग 33', 'Tunnel 33', 'pending_review'],
  ].map(([id, series_id, episode_id, title, title_en, status], i) => ({
    ...emptyShort(series_id as string),
    id: id as string,
    episode_id: episode_id as string | null,
    title: title as string,
    title_en: title_en as string,
    caption_en: 'Watch the full story in the app',
    status: status as Short['status'],
    likes: 42_000 - i * 6100,
    duration_sec: 28 + i * 4,
    publish_at: iso(-i * D),
    source: status === 'pending_review' ? 'hermes' : 'admin',
    media_path: `s/${id}/v1/master.m3u8`,
    media_ver: 'v1',
  }));

  const jobs: MediaJob[] = [
    {
      id: 'job-3',
      kind: 'episode',
      target_id: 'haveli-no-13-04',
      incoming_key: 'incoming/7c1e2b8a.mp4',
      status: 'processing',
      error: null,
      created_at: iso(-4 * 60_000),
    },
    {
      id: 'job-2',
      kind: 'episode',
      target_id: 'mahabharat-untold-09',
      incoming_key: 'incoming/2f9d77c0.mp4',
      status: 'done',
      error: null,
      created_at: iso(-3 * H),
    },
    {
      id: 'job-1',
      kind: 'short',
      target_id: 'sh-chai',
      incoming_key: 'incoming/a0b4c3d2.mov',
      status: 'failed',
      error: 'ffmpeg: input has no video stream',
      created_at: iso(-26 * H),
    },
  ];

  const profiles: Profile[] = [
    {
      id: '6f1c1b5e-2c1d-4c7a-9a55-1f2e3d4c5b6a',
      phone: '+919876543210',
      display_name: 'Priya',
      language: 'hi',
      interests: ['mythology', 'romance', 'devotional'],
      created_at: iso(-12 * D),
    },
    {
      id: '0b7e9a51-5d8e-4d51-8f1e-6c2b9a7d3e10',
      phone: '+919812345678',
      display_name: 'Rahul',
      language: 'en',
      interests: ['suspense', 'horror', 'history'],
      created_at: iso(-3 * D),
    },
  ];

  const entitlements: Entitlement[] = [
    {
      user_id: '6f1c1b5e-2c1d-4c7a-9a55-1f2e3d4c5b6a',
      premium_until: iso(200 * D),
      source: 'revenuecat',
      updated_at: iso(-12 * D),
    },
  ];

  const admins: AdminRow[] = [
    { user_id: '11111111-1111-4111-8111-111111111111', role: 'owner', created_at: iso(-60 * D), email: 'owner@demo.kahani' },
    { user_id: '22222222-2222-4222-8222-222222222222', role: 'editor', created_at: iso(-20 * D), email: 'editor@demo.kahani' },
  ];

  return { genres, series, episodes, shorts, jobs, profiles, entitlements, admins, lastPublish: iso(-47 * 60_000) };
}
