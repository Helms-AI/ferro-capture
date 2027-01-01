import '@fontsource/syne/700.css';
import '@fontsource/ibm-plex-mono/400.css';
import './tokens.css';
import './base.css';
import './site.css';
import { startBench } from './bench';
import { startCompare } from './compare';
import { startFrame } from './frame';
import { startLoupe } from './loupe';
import { startMotion } from './motion';
import { startPrivateText } from './private-text';

startMotion();
const moveFrame = startFrame();
const bench = startBench(moveFrame);
startLoupe(bench);
startPrivateText();
startCompare();
