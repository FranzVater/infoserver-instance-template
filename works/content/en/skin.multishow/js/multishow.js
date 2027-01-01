/*
   MULTISHOW ENGINE
   ================
   Reusable slideshow engine. Must be loaded AFTER the trackcontrol object
   is defined in the global scope (i.e. after the <script> block in _wiki.html).

   Expects:
     trackcontrol.global.tracks      — number of active tracks
     trackcontrol.global.clockperiod — interval in ms
     trackcontrol.tracks.changeovertime — ticks between image changes
     trackcontrol.tracks_config[]    — per-track settings (series, startnumber, tickdelay, showcaption, fade)
     trackcontrol.series[][]         — image lists with {file, text}

   Expects HTML elements with IDs: track1_img, track1_img2, track1_html, track2_img, ...
*/

var curtick = 10; // global tick counter; starts at 10 so an image change is triggered immediately

// Build DOM arrays dynamically from trackcontrol.global.tracks — no hardcoded element IDs needed
const trackimages  = [];  // foreground image per track (.fade)
const trackimages2 = [];  // background image per track (.track_bgimg) — receives the new image during crossfade
const tracktexts   = [];  // caption DIV per track (.track_html)
const trackindex   = [];  // current image index per track (initialized by loadFirstState)

for (let i = 1; i <= trackcontrol.global.tracks; i++) {
    trackimages.push (document.getElementById("track" + i + "_img"));
    trackimages2.push(document.getElementById("track" + i + "_img2"));
    tracktexts.push  (document.getElementById("track" + i + "_html"));
}

// Loads an image invisibly into the browser cache. Called after each image is displayed
// so the next image is already loaded when needed.
function preloadImage(file) {
    let img = new Image();
    img.src = file;
}

// Load start images: set both img elements (foreground and background) to the start image
// and preload the next image.
function loadFirstState() {
    for (let i = 0; i < trackcontrol.global.tracks; i++) {
        let s = trackcontrol.tracks_config[i].series;
        let n = trackcontrol.tracks_config[i].startnumber;
        trackindex[i] = n;
        let c = trackcontrol.tracks_config[i].showcaption;
        let f = trackcontrol.series[s][n].file;
        let t = trackcontrol.series[s][n].text;

        trackimages[i].src  = f;  // foreground image
        trackimages2[i].src = f;  // background image (same src, prevents flash on first change)
        if (c == "1") {
            tracktexts[i].innerHTML = t;
        }

        // preload next image — has until the first image change to load
        let nextIndex = (n + 1) % trackcontrol.series[s].length;
        preloadImage(trackcontrol.series[s][nextIndex].file);
    }
}

// Called every second (setInterval). Checks whether each track is due for an image change.
function nextStep() {
    for (let i = 0; i < trackcontrol.global.tracks; i++) {
        let cot  = trackcontrol.tracks.changeovertime;
        let d    = trackcontrol.tracks_config[i].tickdelay;
        let fade = trackcontrol.tracks_config[i].fade;

        // image change due when (curtick - tickdelay) is a multiple of changeovertime
        if (((curtick - d) % cot) == 0) {
            let s = trackcontrol.tracks_config[i].series;
            let c = trackcontrol.tracks_config[i].showcaption;
            // next image in the series (cyclic)
            trackindex[i] = (trackindex[i] + 1) % trackcontrol.series[s].length;

            let f = trackcontrol.series[s][trackindex[i]].file;
            let t = trackcontrol.series[s][trackindex[i]].text;

            if (fade) {
                // crossfade sequence (see multishow.css for the mechanism):
                trackimages2[i].src = f;                      // 1. load new image in the background
                trackimages[i].classList.add("fade-out");      // 2. fade out foreground image (CSS transition)

                setTimeout(() => {
                    trackimages[i].src = f;                   // 3. set foreground image to new image
                    requestAnimationFrame(() => {
                        // 4. requestAnimationFrame ensures the src change is processed by the browser
                        //    before the fade-in transition starts
                        trackimages[i].classList.remove("fade-out");
                    });
                    // 5. preload the image after next — has until the next image change to load
                    let nextIndex = (trackindex[i] + 1) % trackcontrol.series[s].length;
                    preloadImage(trackcontrol.series[s][nextIndex].file);
                }, 1000); // must equal the CSS transition-duration in multishow.css
            } else {
                // hard cut without crossfade
                trackimages[i].src = f;
            }

            if (c == "1") {
                tracktexts[i].innerHTML = t;
            }
        }
    }
    curtick++;
}

// Set start images and start the clock
loadFirstState();
setInterval(nextStep, trackcontrol.global.clockperiod);
