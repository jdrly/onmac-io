import quake from './assets/quake.webp';
import tyria from './assets/tyria.webp';
import republic from './assets/republic.webp';
import galaxies from './assets/galaxies.webp';

export const games = [
  {
    title: 'Quake',
    image: quake,
    url: 'https://quake.onmac.io/',
    description: 'Play all five Quake games natively on Mac,\nwith Metal 3 graphics on Apple silicon.',
  },
  {
    title: 'Guild Wars 2',
    image: tyria,
    url: 'https://gw2onmac.com/',
    description: 'Play through Steam or ArenaNet’s launcher,\nwith Metal graphics on Apple silicon.',
  },
  {
    title: 'Star Wars: The Old Republic',
    image: republic,
    url: 'https://swonmac.com/#swtor',
    description: 'Give the official Mac client a faster graphics\npath with DirectX 9 running on Metal.',
  },
  {
    title: 'Star Wars Galaxies: Legends',
    image: galaxies,
    url: 'https://swonmac.com/#swgl',
    description: 'Return to the galaxy on a Mac with a launcher\nbuilt for the SWG Legends community.',
  },
];
