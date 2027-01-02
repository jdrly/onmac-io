import { useEffect, useId, useRef, useState, type ReactNode } from 'react';
import { SUPPORT_DISCORD_URL } from '@onmac/shared/quake-catalog';
import { APP_NAME, RELEASES_URL, REPO_URL, SITE_DOMAIN, SITE_URL } from '../data';
import type { IconName } from '../icons';
import Icon from './Icon';
import { appIcons, defaults, licenses, licenseText, wallpapers, type AppIconId, type WallpaperId } from './launcher-data';
import { loopUrl, playLoop } from '../wallpaper-loop';

export interface LauncherNote {
  version: string;
  title: string;
  date: string;
  badge?: string;
  summary: string;
  bodyHtml: string;
}

interface Props {
  downloadUrl: string;
  stableVersion?: string;
  previewVersion?: string;
  notes: LauncherNote[];
}

type DrawerKind = 'settings' | 'patch' | 'social' | 'legal';
type Settings = typeof defaults;
type Change = <K extends keyof Settings>(key: K, value: Settings[K]) => void;
type Option = readonly [value: string, label: string];

const tabs = [
  ['graphics', 'Graphics', 'monitor'],
  ['input', 'Game & Input', 'keyboard'],
  ['maintenance', 'Maintenance', 'wrench'],
  ['launcher', 'Launcher', 'app-window'],
] as const;
type TabId = (typeof tabs)[number][0];

const art = (name: string) => `/art/prototype/${name}`;

function Segments({ label, options, value, onChange }: {
  label: string;
  options: readonly Option[];
  value: string;
  onChange: (value: string) => void;
}) {
  const name = useId();
  return (
    <div className="segments" role="radiogroup" aria-label={label}>
      {options.map(([id, text]) => (
        <label key={id}>
          <input type="radio" name={name} value={id} checked={id === value} onChange={() => onChange(id)} />
          <span>{text}</span>
        </label>
      ))}
    </div>
  );
}

function Select({ label, options, value, onChange }: {
  label: string;
  options: readonly Option[];
  value: string;
  onChange: (value: string) => void;
}) {
  return (
    <span className="select">
      <select aria-label={label} value={value} onChange={(event) => onChange(event.target.value)}>
        {options.map(([id, text]) => <option key={id} value={id}>{text}</option>)}
      </select>
      <Icon name="chevron-down" size={15} />
    </span>
  );
}

function Row({ title, subtitle, wide, children }: {
  title: string;
  subtitle?: string;
  wide?: boolean;
  children: ReactNode;
}) {
  return (
    <div className={wide ? 'row row-wide' : 'row'}>
      <div className="row-text">
        <span>{title}</span>
        {subtitle && <small>{subtitle}</small>}
      </div>
      {children}
    </div>
  );
}

function SwitchRow({ title, subtitle, on, disabled, onChange }: {
  title: string;
  subtitle?: string;
  on: boolean;
  disabled?: boolean;
  onChange: (on: boolean) => void;
}) {
  return (
    <Row title={title} subtitle={subtitle}>
      <button
        type="button"
        className="switch"
        role="switch"
        aria-checked={on}
        aria-label={title}
        disabled={disabled}
        onClick={() => onChange(!on)}
      />
    </Row>
  );
}

function ActionRow({ title, action, note, danger }: {
  title: string;
  action: string;
  note: string;
  danger?: boolean;
}) {
  const [shown, setShown] = useState(false);
  return (
    <div className="row">
      <div className="row-text">
        <span>{title}</span>
        <small role="status">{shown && note}</small>
      </div>
      <button type="button" className={danger ? 'pill pill-danger' : 'pill'} onClick={() => setShown(true)}>
        {action}
      </button>
    </div>
  );
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section>
      <h4>{title}</h4>
      <div className="card">{children}</div>
    </section>
  );
}

function OffsetField({ axis, value, onChange }: {
  axis: string;
  value: number;
  onChange: (value: number) => void;
}) {
  const [text, setText] = useState(String(value));
  const commit = () => {
    const parsed = Number.parseInt(text, 10);
    const next = Number.isNaN(parsed) ? value : Math.min(4096, Math.max(-4096, parsed));
    setText(String(next));
    onChange(next);
  };
  return (
    <label className="offset">
      {axis}
      <input
        aria-label={`Overlay ${axis} offset`}
        value={text}
        onChange={(event) => setText(event.target.value)}
        onBlur={commit}
        onKeyDown={(event) => event.key === 'Enter' && commit()}
      />
    </label>
  );
}

const renderers: Option[] = [['dx9', 'DirectX 9'], ['dx12', 'DirectX 12']];
const overlayLines: Option[] = [
  ['fps', 'FPS'], ['frametime', 'Frame time'], ['gpu', 'GPU time'], ['draws', 'Draws'],
  ['cpu', 'Driver CPU'], ['switches', 'Switches'], ['version', 'Version'],
];
const overlayPositions: Option[] = [
  ['top-left', 'Top Left'], ['top-center', 'Top Center'], ['top-right', 'Top Right'],
  ['center-left', 'Center Left'], ['center', 'Center'], ['center-right', 'Center Right'],
  ['bottom-left', 'Bottom Left'], ['bottom-center', 'Bottom Center'], ['bottom-right', 'Bottom Right'],
];

function GraphicsPane({ values, set }: { values: Settings; set: Change }) {
  const dx9 = values.renderer === 'dx9';
  const toggleLine = (id: string) => {
    const on = values.overlayLines.includes(id);
    set('overlayLines', on ? values.overlayLines.filter((line) => line !== id) : [...values.overlayLines, id]);
  };
  return (
    <>
      <Section title="Display">
        <Row title="Renderer" wide>
          <Segments label="Renderer" options={renderers} value={values.renderer} onChange={(v) => set('renderer', v)} />
        </Row>
        {dx9 && (
          <Row title="MetalFX Upscaling" subtitle="Use Off or Medium for Anti-Aliasing.">
            <Select
              label="MetalFX Upscaling"
              options={[['off', 'Off'], ['quality', 'Quality (75%)'], ['balanced', 'Balanced (67%)'], ['performance', 'Performance (50%)']]}
              value={values.metalfx}
              onChange={(v) => set('metalfx', v)}
            />
          </Row>
        )}
        <SwitchRow title="Retina Mode" subtitle="Renders at 2× pixels (1080p scaling renders at 4K)." on={values.retina} onChange={(v) => set('retina', v)} />
        <SwitchRow title="Native Fullscreen" subtitle="Opens the game in its own fullscreen Space." on={values.fullscreen} onChange={(v) => set('fullscreen', v)} />
        <SwitchRow
          title="VSync"
          subtitle={dx9
            ? 'Reduces screen tearing and overrides the in-game setting.'
            : 'Caps the game at your display’s limit when Frame Rate Limit is Off.'}
          on={values.vsync}
          onChange={(v) => set('vsync', v)}
        />
      </Section>
      <Section title="Performance">
        <Row title="Frame Rate Limit" wide>
          <Segments
            label="Frame Rate Limit"
            options={[['0', 'Off'], ['30', '30'], ['40', '40'], ['60', '60'], ['120', '120']]}
            value={values.fpsLimit}
            onChange={(v) => set('fpsLimit', v)}
          />
        </Row>
        <SwitchRow title="Only on battery" on={values.fpsBattery} disabled={values.fpsLimit === '0'} onChange={(v) => set('fpsBattery', v)} />
      </Section>
      {dx9 && (
        <Section title="Performance Overlay">
          <SwitchRow title="Show Overlay" on={values.overlay} onChange={(v) => set('overlay', v)} />
          {values.overlay && (
            <>
              <Row title="Lines" wide>
                <div className="lines" role="group" aria-label="Overlay lines">
                  {overlayLines.map(([id, label]) => (
                    <label key={id}>
                      <input
                        type="checkbox"
                        checked={values.overlayLines.includes(id)}
                        disabled={values.overlayLines.length === 1 && values.overlayLines[0] === id}
                        onChange={() => toggleLine(id)}
                      />
                      {label}
                    </label>
                  ))}
                </div>
              </Row>
              <Row title="Position">
                <Select label="Position" options={overlayPositions} value={values.overlayPosition} onChange={(v) => set('overlayPosition', v)} />
              </Row>
              <Row title="Offset in Points" wide>
                <div className="offsets">
                  <OffsetField axis="X" value={values.overlayX} onChange={(v) => set('overlayX', v)} />
                  <OffsetField axis="Y" value={values.overlayY} onChange={(v) => set('overlayY', v)} />
                </div>
              </Row>
            </>
          )}
        </Section>
      )}
    </>
  );
}

function InputPane({ values, set }: { values: Settings; set: Change }) {
  return (
    <>
      <Section title="Game">
        <SwitchRow title="Game Mode" on={values.gameMode} onChange={(v) => set('gameMode', v)} />
        <SwitchRow title="Metal HUD" on={values.metalHud} onChange={(v) => set('metalHud', v)} />
      </Section>
      <Section title="Controls">
        <SwitchRow title="Ignore Keyboard Layout for Keybinds" on={values.physicalKeyboard} onChange={(v) => set('physicalKeyboard', v)} />
        <Row title="Mouse-Look Speed" wide>
          <Segments
            label="Mouse-Look Speed"
            options={[['0.5', '0.5×'], ['1', '1×'], ['1.5', '1.5×'], ['2', '2×']]}
            value={values.mouseLook}
            onChange={(v) => set('mouseLook', v)}
          />
        </Row>
        <Row title="Cursor Size">
          <Select
            label="Cursor Size"
            options={[['1', '1x (Standard)'], ['1.5', '1.5x'], ['2', '2x']]}
            value={values.cursorSize}
            onChange={(v) => set('cursorSize', v)}
          />
        </Row>
      </Section>
    </>
  );
}

function MaintenancePane({ values, set, stableVersion }: {
  values: Settings;
  set: Change;
  stableVersion?: string;
}) {
  return (
    <>
      <Section title={APP_NAME}>
        <ActionRow
          title="Launcher Updates"
          action="Check Now"
          note={stableVersion ? `${stableVersion} is the latest stable release.` : 'See GitHub for the latest release.'}
        />
        <SwitchRow title="Automatic Updates" on={values.autoUpdates} onChange={(v) => set('autoUpdates', v)} />
      </Section>
      <Section title="Diagnostics">
        <SwitchRow title="Debug Logging" on={values.debugLogging} onChange={(v) => set('debugLogging', v)} />
        <SwitchRow
          title="Shader Recipes"
          subtitle="Include sanitized DX9 shader recipes in collected logs."
          on={values.shaderRecipes}
          onChange={(v) => set('shaderRecipes', v)}
        />
        <ActionRow title="Log Archive" action="Collect Logs" note="In the app, this saves a zip for bug reports." />
      </Section>
      <Section title="Installation">
        <ActionRow title="Game Files" action="Open Game Folder" note="In the app, this opens the SWTOR folder in Finder." />
        <ActionRow title="Engine" action="Repair Engine" note="In the app, this reinstalls the engine." />
        <ActionRow
          title="Game Environment"
          action="Reset Game Environment"
          note="In the app, this rebuilds the game environment and keeps your SWTOR settings and player data."
        />
        <ActionRow
          title={APP_NAME}
          action="Uninstall"
          danger
          note="In the app, this removes the engine and settings and restores the official launcher."
        />
      </Section>
    </>
  );
}

function Picked({ on }: { on: boolean }) {
  return <i className={on ? 'picked is-on' : 'picked'}>{on && <Icon name="check" size={12} />}</i>;
}

function LauncherPane({ values, set }: { values: Settings; set: Change }) {
  return (
    <>
      <section>
        <h4>App Icon</h4>
        <div className="icon-grid">
          {appIcons.map(({ id, label }) => (
            <button key={id} type="button" aria-pressed={values.icon === id} onClick={() => set('icon', id)}>
              <img src={art(`icon-${id}.svg`)} alt="" width="62" height="62" />
              <span>{label}</span>
              {values.icon === id && <Picked on />}
            </button>
          ))}
        </div>
        <p>Choose which icon appears in the Dock.</p>
      </section>
      <section>
        <h4>Wallpapers</h4>
        <div className="wallpaper-grid">
          {wallpapers.map(({ id, label, focus }) => (
            <button key={id} type="button" aria-pressed={values.wallpaper === id} onClick={() => set('wallpaper', id)}>
              <img src={art(`thumb-${id}.webp`)} alt="" width="480" height="299" style={{ objectPosition: focus }} />
              <span>{label}</span>
              <Picked on={values.wallpaper === id} />
            </button>
          ))}
        </div>
        <p>Choose the artwork shown behind the launcher.</p>
      </section>
      <Section title="Motion">
        <SwitchRow
          title="Launcher Animations"
          subtitle="Waveform, status pulse and transitions."
          on={values.animations}
          onChange={(v) => set('animations', v)}
        />
      </Section>
    </>
  );
}

function SettingsBody({ values, set, stableVersion }: {
  values: Settings;
  set: Change;
  stableVersion?: string;
}) {
  const [tab, setTab] = useState<TabId>('graphics');
  const buttons = useRef<(HTMLButtonElement | null)[]>([]);
  const selected = tabs.findIndex(([id]) => id === tab);
  const panes: Record<TabId, ReactNode> = {
    graphics: <GraphicsPane values={values} set={set} />,
    input: <InputPane values={values} set={set} />,
    maintenance: <MaintenancePane values={values} set={set} stableVersion={stableVersion} />,
    launcher: <LauncherPane values={values} set={set} />,
  };
  const move = (key: string) => {
    const step = key === 'ArrowRight' ? 1 : key === 'ArrowLeft' ? -1 : 0;
    const next = tabs[selected + step];
    if (!step || !next) return;
    setTab(next[0]);
    buttons.current[selected + step]?.focus();
  };
  return (
    <>
      <div className="tabs" role="tablist" aria-label="Settings" onKeyDown={(event) => move(event.key)}>
        {tabs.map(([id, label, icon], index) => (
          <button
            key={id}
            ref={(node) => { buttons.current[index] = node; }}
            type="button"
            role="tab"
            id={`launcher-tab-${id}`}
            aria-controls={`launcher-pane-${id}`}
            aria-selected={id === tab}
            tabIndex={id === tab ? 0 : -1}
            onClick={() => setTab(id)}
          >
            <Icon name={icon} size={19} />
            {label}
          </button>
        ))}
      </div>
      <div className="panes">
        <div className="pane-strip" style={{ transform: `translateX(${-100 * selected}%)` }}>
          {tabs.map(([id]) => (
            <div
              key={id}
              className="drawer-body"
              role="tabpanel"
              id={`launcher-pane-${id}`}
              aria-labelledby={`launcher-tab-${id}`}
              inert={id !== tab}
              data-lenis-prevent
            >
              {panes[id]}
            </div>
          ))}
        </div>
      </div>
      <footer>{tab === 'launcher' ? 'Changes apply immediately' : 'Changes apply on next launch'}</footer>
    </>
  );
}

function PatchBody({ notes, stableVersion }: { notes: LauncherNote[]; stableVersion?: string }) {
  return (
    <>
      <div className="drawer-body notes" data-lenis-prevent tabIndex={0} role="region" aria-label="Release notes">
        {notes.map((note, index) => (
          <article key={note.version}>
            <h4>
              {note.title}
              {note.badge && <em>{note.badge}</em>}
            </h4>
            <time>{note.date}</time>
            {note.summary && <p>{note.summary}</p>}
            {note.bodyHtml && (
              <details className="full-notes" open={index === 0}>
                <summary>Full release notes <Icon name="chevron-down" size={15} /></summary>
                <div className="prose" dangerouslySetInnerHTML={{ __html: note.bodyHtml }} />
              </details>
            )}
          </article>
        ))}
        {notes.length === 0 && <p>Read the release notes on GitHub.</p>}
      </div>
      <footer>
        {stableVersion ? `Latest stable version ${stableVersion}` : APP_NAME}
        <a href={RELEASES_URL}><Icon name="arrow-up-right" size={14} />View on GitHub</a>
      </footer>
    </>
  );
}

const socialLinks: { title: string; links: { icon: IconName; label: string; action: string; href: string }[] }[] = [
  { title: 'Discord', links: [{ icon: 'messages-square', label: 'Discord', action: 'Join', href: SUPPORT_DISCORD_URL }] },
  {
    title: 'Websites',
    links: [
      { icon: 'globe', label: 'Website', action: 'Visit', href: `${SITE_URL}/` },
      { icon: 'code-xml', label: 'GitHub', action: 'View', href: REPO_URL },
    ],
  },
];

function SocialBody() {
  return (
    <>
      <div className="drawer-body" data-lenis-prevent>
        {socialLinks.map(({ title, links }) => (
          <Section key={title} title={title}>
            {links.map(({ icon, label, action, href }) => (
              <div className="row social" key={label}>
                <Icon name={icon} size={19} />
                <span>{label}</span>
                <a className="pill" href={href} aria-label={`${action} ${label}`}>
                  {action}<Icon name="arrow-up-right" size={13} />
                </a>
              </div>
            ))}
          </Section>
        ))}
      </div>
      <footer>Links open in your browser</footer>
    </>
  );
}

function LegalBody({ license, openLicense, openSettings }: {
  license: string | null;
  openLicense: (id: string | null) => void;
  openSettings: () => void;
}) {
  const [text, setText] = useState('');
  const back = useRef<HTMLButtonElement>(null);
  const rows = useRef<Record<string, HTMLButtonElement | null>>({});
  const previous = useRef<string | null>(null);
  const notice = licenses.find(({ id }) => id === license);

  useEffect(() => {
    if (!license) {
      if (previous.current) rows.current[previous.current]?.focus();
      previous.current = null;
      return;
    }
    let current = true;
    previous.current = license;
    back.current?.focus();
    setText('');
    licenseText(license).then(
      (body) => current && setText(body),
      () => current && setText('The license text could not be loaded. Find it on GitHub.'),
    );
    return () => { current = false; };
  }, [license]);

  return (
    <>
      <div className="drawer-body" key={license} data-lenis-prevent>
        {notice ? (
          <div className="license">
            <button type="button" ref={back} onClick={() => openLicense(null)}>
              <Icon name="chevron-left" size={15} />All notices
            </button>
            <h4>{notice.title}</h4>
            <small>{notice.kind}</small>
            <pre>{text}</pre>
          </div>
        ) : (
          <>
            <Section title="Disclaimer">
              <div className="disclaimer">
                <strong>{APP_NAME}</strong>
                <p>SWTOR on Mac is an independent fan-made wrapper. I’m not affiliated with Broadsword or Lucasfilm.</p>
              </div>
            </Section>
            <Section title="Open source licenses">
              {licenses.map(({ id, title, kind }) => (
                <button
                  key={id}
                  ref={(node) => { rows.current[id] = node; }}
                  type="button"
                  className="row license-row"
                  onClick={() => openLicense(id)}
                >
                  <span className="row-text"><span>{title}</span><small>{kind}</small></span>
                  <Icon name="chevron-right" size={16} />
                </button>
              ))}
            </Section>
          </>
        )}
      </div>
      <footer>
        Jan Drlý
        <button type="button" onClick={openSettings}><Icon name="sliders-horizontal" size={14} />Settings</button>
      </footer>
    </>
  );
}

function WallpaperLoop({ id, focus }: { id: WallpaperId; focus?: string }) {
  const video = useRef<HTMLVideoElement>(null);
  useEffect(() => playLoop(video.current!, loopUrl(id)), [id]);
  return (
    <video
      ref={video}
      className="loop"
      width="2240"
      height="1400"
      style={{ objectPosition: focus }}
      muted
      loop
      autoPlay
      playsInline
      disableRemotePlayback
      disablePictureInPicture
      aria-hidden="true"
    />
  );
}

const drawerTitles: Record<DrawerKind, string> = {
  settings: 'Settings',
  patch: 'Patch notes',
  social: 'Social',
  legal: 'Legal info',
};
const drawerBadges: Partial<Record<DrawerKind, string>> = { patch: 'THE OLD REPUBLIC', legal: SITE_DOMAIN };

export default function Launcher({ downloadUrl, stableVersion, previewVersion, notes }: Props) {
  const [values, setValues] = useState(defaults);
  const [drawer, setDrawer] = useState<DrawerKind | null>(null);
  const [closing, setClosing] = useState(false);
  const [license, setLicense] = useState<string | null>(null);
  const [layers, setLayers] = useState([{ key: 0, id: defaults.wallpaper }]);
  const closeButton = useRef<HTMLButtonElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  const covered = drawer !== null && !closing;

  const set: Change = (key, value) => {
    setValues((current) => ({ ...current, [key]: value }));
    if (key === 'wallpaper' && value !== values.wallpaper) {
      const id = value as Settings['wallpaper'];
      setLayers((current) => [...current, { key: current[current.length - 1].key + 1, id }]);
    }
  };

  const reveal = (layer: HTMLElement, key: number) => {
    layer.dataset.loaded = '';
    Promise.allSettled(layer.getAnimations().map(({ finished }) => finished)).then(() => {
      setLayers((current) => current.slice(current.findIndex((item) => item.key === key)));
    });
  };

  const open = (kind: DrawerKind) => {
    if (!covered) opener.current = document.activeElement as HTMLElement | null;
    setLicense(null);
    setClosing(false);
    setDrawer(kind);
  };
  const close = () => {
    if (values.animations && !matchMedia('(prefers-reduced-motion: reduce)').matches) setClosing(true);
    else setDrawer(null);
  };

  useEffect(() => {
    if (covered) {
      closeButton.current?.focus({ preventScroll: true });
    } else {
      opener.current?.focus({ preventScroll: true });
      opener.current = null;
    }
  }, [covered, drawer]);

  useEffect(() => {
    if (!covered) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented) return;
      if (license) setLicense(null);
      else close();
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  });

  const icon = appIcons.find(({ id }) => id === values.icon) ?? appIcons[0];

  return (
    <div className={values.animations ? 'launcher' : 'launcher is-still'}>
      <div className="window" role="group" aria-label="SWTOR on Mac launcher preview">
        <div className="backdrop" aria-hidden="true">
          {layers.map(({ key, id }) => {
            const focus = wallpapers.find((wallpaper) => wallpaper.id === id)?.focus;
            return (
              <div key={key} className={key === 0 ? 'layer' : 'layer fade'} data-wallpaper={id}>
                <img
                  src={art(`wallpaper-${id}.webp`)}
                  alt=""
                  width="1680"
                  height="1048"
                  style={{ objectPosition: focus }}
                  onLoad={(event) => reveal(event.currentTarget.parentElement!, key)}
                />
                {values.animations && <WallpaperLoop id={id} focus={focus} />}
              </div>
            );
          })}
        </div>
        <div className="lights" aria-hidden="true"><i /><i /><i /></div>
        <div className="stage" inert={covered}>
          <div className="utilities">
            <button type="button" onClick={() => open('patch')}>Patch Notes</button>
            <button type="button" aria-label="Social" onClick={() => open('social')}>
              <Icon name="brand-discord-filled" size={22} />
            </button>
            <button type="button" aria-label="Settings" onClick={() => open('settings')}>
              <Icon name="sliders-horizontal" size={18} />
            </button>
          </div>
          <div className="stage-main">
            <span className="status"><i />Ready</span>
            <img src="/art/swtor-logo.webp" alt="Star Wars: The Old Republic" width="1092" height="310" />
            <Segments label="Renderer" options={renderers} value={values.renderer} onChange={(v) => set('renderer', v)} />
          </div>
          <a className="cta stage-download" href={downloadUrl}>
            <Icon name="download" size={19} />Download{stableVersion && ` ${stableVersion}`}
          </a>
          <div className="stage-footer">
            <a href={`${SITE_URL}/`}>{SITE_DOMAIN}</a>
            <a href="https://onmac.io/">onmac.io</a>
            <button type="button" onClick={() => open('legal')}><Icon name="info" size={14} />Legal info</button>
            {previewVersion && <span>v{previewVersion}</span>}
          </div>
        </div>
        {drawer && (
          <>
            <div className={closing ? 'shade is-closing' : 'shade'} onClick={close} />
            <div
              key={drawer}
              className={closing ? 'drawer is-closing' : 'drawer'}
              role="dialog"
              aria-labelledby="launcher-drawer-title"
              inert={closing}
              onAnimationEnd={(event) => {
                if (closing && event.target === event.currentTarget) setDrawer(null);
              }}
            >
              <header>
                <h3 id="launcher-drawer-title">{drawerTitles[drawer]}</h3>
                {drawerBadges[drawer] && <span>{drawerBadges[drawer]}</span>}
                <button type="button" ref={closeButton} aria-label="Close drawer" onClick={close}>
                  <Icon name="x" size={15} />
                </button>
              </header>
              {drawer === 'settings' && <SettingsBody values={values} set={set} stableVersion={stableVersion} />}
              {drawer === 'patch' && <PatchBody notes={notes} stableVersion={stableVersion} />}
              {drawer === 'social' && <SocialBody />}
              {drawer === 'legal' && (
                <LegalBody license={license} openLicense={setLicense} openSettings={() => open('settings')} />
              )}
            </div>
          </>
        )}
      </div>
      <div className="dock" role="img" aria-label={`Dock icon: ${icon.label}`}>
        <img src={art(`icon-${icon.id satisfies AppIconId}.svg`)} alt="" width="64" height="64" />
        <i />
      </div>
    </div>
  );
}
