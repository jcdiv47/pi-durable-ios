// The app's icons: Lucide (ISC, see ./icons/LICENSE), one stroke family, drawn through `Icon`.

import archive from "./icons/archive.svg";
import archiveRestore from "./icons/archive-restore.svg";
import arrowDown from "./icons/arrow-down.svg";
import arrowUp from "./icons/arrow-up.svg";
import brain from "./icons/brain.svg";
import check from "./icons/check.svg";
import chevronDown from "./icons/chevron-down.svg";
import chevronLeft from "./icons/chevron-left.svg";
import chevronRight from "./icons/chevron-right.svg";
import circleAlert from "./icons/circle-alert.svg";
import circleCheck from "./icons/circle-check.svg";
import circleX from "./icons/circle-x.svg";
import clock from "./icons/clock.svg";
import copy from "./icons/copy.svg";
import cpu from "./icons/cpu.svg";
import ellipsis from "./icons/ellipsis.svg";
import fileText from "./icons/file-text.svg";
import gitBranch from "./icons/git-branch.svg";
import globe from "./icons/globe.svg";
import info from "./icons/info.svg";
import keyRound from "./icons/key-round.svg";
import list from "./icons/list.svg";
import loaderCircle from "./icons/loader-circle.svg";
import messageSquare from "./icons/message-square.svg";
import pencil from "./icons/pencil.svg";
import plug from "./icons/plug.svg";
import plus from "./icons/plus.svg";
import refreshCw from "./icons/refresh-cw.svg";
import search from "./icons/search.svg";
import server from "./icons/server.svg";
import settings from "./icons/settings.svg";
import shieldCheck from "./icons/shield-check.svg";
import slidersHorizontal from "./icons/sliders-horizontal.svg";
import sparkles from "./icons/sparkles.svg";
import square from "./icons/square.svg";
import terminal from "./icons/terminal.svg";
import trash2 from "./icons/trash-2.svg";
import wifiOff from "./icons/wifi-off.svg";
import wrench from "./icons/wrench.svg";
import x from "./icons/x.svg";

export const icons = {
  "archive": archive,
  "archive-restore": archiveRestore,
  "arrow-down": arrowDown,
  "arrow-up": arrowUp,
  "brain": brain,
  "check": check,
  "chevron-down": chevronDown,
  "chevron-left": chevronLeft,
  "chevron-right": chevronRight,
  "circle-alert": circleAlert,
  "circle-check": circleCheck,
  "circle-x": circleX,
  "clock": clock,
  "copy": copy,
  "cpu": cpu,
  "ellipsis": ellipsis,
  "file-text": fileText,
  "git-branch": gitBranch,
  "globe": globe,
  "info": info,
  "key-round": keyRound,
  "list": list,
  "loader-circle": loaderCircle,
  "message-square": messageSquare,
  "pencil": pencil,
  "plug": plug,
  "plus": plus,
  "refresh-cw": refreshCw,
  "search": search,
  "server": server,
  "settings": settings,
  "shield-check": shieldCheck,
  "sliders-horizontal": slidersHorizontal,
  "sparkles": sparkles,
  "square": square,
  "terminal": terminal,
  "trash-2": trash2,
  "wifi-off": wifiOff,
  "wrench": wrench,
  "x": x,
} as const;

export type IconName = keyof typeof icons;
