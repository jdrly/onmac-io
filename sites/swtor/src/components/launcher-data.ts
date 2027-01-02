export const appIcons = [
  { id: 'republic', label: 'Old Republic' },
  { id: 'revan', label: 'Revan' },
  { id: 'malgus', label: 'Malgus' },
  { id: 'jadus', label: 'Jadus' },
  { id: 'nihilus', label: 'Nihilus' },
  { id: 'lana', label: 'Lana' },
  { id: 'theron', label: 'Theron' },
  { id: 'rikan', label: "Ri'kan" },
  { id: 'sahar', label: "Sa'har" },
  { id: 'nul', label: 'Darth Nul' },
] as const;

export const wallpapers = [
  { id: 'revan', label: 'Darth Revan', focus: '70% 25%' },
  { id: 'nihilus', label: 'Darth Nihilus', focus: '72% 22%' },
  { id: 'jadus', label: 'Darth Jadus', focus: '70% 20%' },
  { id: 'lana', label: 'Lana Beniko', focus: '74% 18%' },
  { id: 'theron', label: 'Theron Shan', focus: '72% 18%' },
  { id: 'rikan', label: "Ri'kan", focus: '70% 18%' },
  { id: 'sahar', label: "Sa'har Kateen", focus: '72% 18%' },
  { id: 'nul', label: 'Darth Nul', focus: '74% 18%' },
] as const;

export type AppIconId = (typeof appIcons)[number]['id'];
export type WallpaperId = (typeof wallpapers)[number]['id'];

export const defaults = {
  renderer: 'dx9',
  metalfx: 'off',
  retina: true,
  fullscreen: true,
  vsync: true,
  fpsLimit: '0',
  fpsBattery: false,
  overlay: false,
  overlayLines: ['fps', 'frametime', 'draws', 'version'],
  overlayPosition: 'top-right',
  overlayX: 0,
  overlayY: 0,
  gameMode: true,
  metalHud: false,
  physicalKeyboard: true,
  mouseLook: '1',
  cursorSize: '1',
  autoUpdates: true,
  debugLogging: false,
  shaderRecipes: false,
  animations: true,
  icon: 'republic' as AppIconId,
  wallpaper: 'revan' as WallpaperId,
};

export const licenses = [
  { id: 'swtor', title: 'SWTOR on Mac', kind: 'zlib' },
  { id: 'kit', title: 'Launcher Kit', kind: 'MIT' },
  { id: 'barlow', title: 'Barlow Condensed', kind: 'SIL OFL 1.1' },
  { id: 'inter', title: 'Inter', kind: 'SIL OFL 1.1' },
  { id: 'lucide', title: 'Lucide', kind: 'ISC and MIT' },
  { id: 'tabler', title: 'Tabler Icons', kind: 'MIT' },
  { id: 'phosphor', title: 'Phosphor Icons', kind: 'MIT' },
  { id: 'sparkle', title: 'Sparkle', kind: 'MIT' },
] as const;

const texts = import.meta.glob<string>('../licenses/*.txt', { query: '?raw', import: 'default' });

export const licenseText = (id: string) => texts[`../licenses/${id}.txt`]();
