// Shared client helpers for nachna.com web pages (Home, Studio, Artist)
window.NachnaWeb = (() => {
  const APP_STORE_URL = "https://apps.apple.com/in/app/nachna-discover-dance/id6746702742";

  const STUDIO_AREAS = {
    manifestbytmn: "Sarjapur",
    "vins.dance.co": "Koramangala",
    "dance.inn.bangalore": "JP Nagar",
    dance_n_addiction: "HSR Layout",
    theroyaldancespace: "Koramangala",
    beinrtribe: "Koramangala",
    goodmove_studios: "Koramangala",
    "chapterone.move": "Koramangala",
    tangerineartsstudio: "Bandra West",
    taranggstudio: "Bandra / Khar",
    allthingsstudio: "Andheri West",
    yellowstripedance: "Saket",
    malangdancecompany: "Ashok Vihar",
    "10ftdown.studios": "CR Park & Gurugram",
    peachdancestudio: "Rohini",
  };

  const STUDIO_COLORS = {
    manifestbytmn: "#e11d48",
    "dance.inn.bangalore": "#ea580c",
    "vins.dance.co": "#4f46e5",
    dance_n_addiction: "#7c3aed",
    theroyaldancespace: "#d97706",
    beinrtribe: "#059669",
    goodmove_studios: "#0284c7",
    "chapterone.move": "#b45309",
    tangerineartsstudio: "#f97316",
    taranggstudio: "#0d9488",
    allthingsstudio: "#9333ea",
    yellowstripedance: "#ca8a04",
    malangdancecompany: "#db2777",
    "10ftdown.studios": "#2563eb",
    peachdancestudio: "#fb7185",
  };

  function esc(str) {
    return String(str ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function titleCase(str) {
    if (!str) return "";
    return String(str)
      .trim()
      .split(/\s+/)
      .map((w) => {
        if (/^[A-Z0-9&()[\]]+$/.test(w) && w.length <= 4) return w;
        if (w.toLowerCase() === "x") return "×";
        if (w.toLowerCase() === "dmk") return "DMK";
        return w.replace(/^([(\["']*)([a-z])/, (_, pre, ch) => pre + ch.toUpperCase());
      })
      .join(" ");
  }

  function parsePriceNum(w) {
    if (w.current_price && Number(w.current_price) > 0) return Math.round(Number(w.current_price));
    const raw = w.pricing_info || "";
    const m = raw.match(/₹\s*([0-9,]+)/);
    if (m) return parseInt(m[1].replace(/,/g, ""), 10);
    const n = raw.match(/\b([0-9]{3,4})\b/);
    return n ? parseInt(n[1], 10) : null;
  }

  function parsePrice(w) {
    const n = parsePriceNum(w);
    return n ? `₹${n.toLocaleString("en-IN")}` : "See tiers";
  }

  function parsePriceTiers(w) {
    if (!w.pricing_info) return [parsePrice(w)];
    return String(w.pricing_info)
      .split(/\n+/)
      .map((s) => s.trim())
      .filter(Boolean);
  }

  function parseDateParts(dateStr, fallbackDay) {
    const raw = (dateStr || "").trim();
    const m = raw.match(/^(\d+)(?:st|nd|rd|th)?\s+([A-Za-z]+)(?:\s*\(([^)]+)\))?/i);
    if (m) {
      const num = m[1];
      const mon = m[2].slice(0, 3);
      const dayShort = (m[3] || fallbackDay || "").slice(0, 3);
      const dayMap = {
        Mon: "Monday",
        Tue: "Tuesday",
        Wed: "Wednesday",
        Thu: "Thursday",
        Fri: "Friday",
        Sat: "Saturday",
        Sun: "Sunday",
      };
      const capDay = dayShort ? dayShort.charAt(0).toUpperCase() + dayShort.slice(1).toLowerCase() : "";
      const capMon = mon.charAt(0).toUpperCase() + mon.slice(1).toLowerCase();
      return {
        key: `${num} ${capMon}`,
        shortLabel: capDay ? `${capDay} ${num} ${capMon}` : `${num} ${capMon}`,
        longLabel: dayMap[capDay] ? `${dayMap[capDay]}, ${num} ${capMon}` : `${num} ${capMon}`,
        full: raw,
      };
    }
    return {
      key: raw || fallbackDay || "Upcoming",
      shortLabel: raw || fallbackDay || "Upcoming",
      longLabel: raw || fallbackDay || "Upcoming",
      full: raw || fallbackDay || "Upcoming",
    };
  }

  function resolveArtistImages(artistImageUrls, artistIdList) {
    const rawUrls = Array.isArray(artistImageUrls) ? artistImageUrls : [];
    const rawIds = Array.isArray(artistIdList) ? artistIdList : [];
    const maxLen = Math.max(rawUrls.length, rawIds.length);
    const out = [];
    const seen = new Set();
    for (let i = 0; i < maxLen; i++) {
      let url = "";
      if (i < rawUrls.length && rawUrls[i] && String(rawUrls[i]).trim()) {
        url = String(rawUrls[i]).trim();
      } else if (i < rawIds.length && rawIds[i] && String(rawIds[i]).trim()) {
        url = `/api/image/artist/${String(rawIds[i]).trim()}`;
      }
      if (url && !seen.has(url)) {
        seen.add(url);
        out.push(url);
      }
    }
    return out;
  }

  function renderArtistThumb(artistImgs, artistLabel, studioImg, studioName, opts) {
    const imgs = Array.isArray(artistImgs) ? artistImgs.filter(Boolean) : [];
    const isModal = opts && opts.isModal;
    const fbStyle = isModal ? ` style="width:42px;height:42px;"` : "";
    const errStyle = isModal ? "this.style.width='40px';this.style.height='40px';" : "";
    const modalDim = isModal ? ` style="width:68px;height:68px;"` : "";
    if (!imgs.length) {
      return `<div class="tl-thumb"${modalDim}><img class="logo-fb"${fbStyle} src="${esc(studioImg)}" alt="${esc(studioName)}" loading="lazy" /></div>`;
    }
    if (imgs.length === 1) {
      return `<div class="tl-thumb"${modalDim}><img class="portrait" src="${esc(imgs[0])}" alt="${esc(artistLabel)}" loading="lazy" onerror="this.className='logo-fb';${errStyle}this.src='${esc(studioImg)}';" /></div>`;
    }
    const visible = imgs.slice(0, 3);
    const extra = imgs.length - 3;
    const stackCls = visible.length === 2 ? "tl-overlap-2" : "tl-overlap-3";
    const modalCls = isModal ? " tl-thumb-modal" : "";
    return `
      <div class="tl-thumb tl-thumb-overlap${modalCls}">
        <div class="tl-overlap-stack ${stackCls}">
          ${visible.map((src, idx) => `
            <div class="tl-overlap-photo">
              <img src="${esc(src)}" alt="${esc(artistLabel)}" loading="lazy" onerror="this.src='${esc(studioImg)}';this.style.objectFit='contain';" />
              ${idx === 2 && extra > 0 ? `<span class="tl-overlap-more">+${extra}</span>` : ""}
            </div>
          `).join("")}
        </div>
      </div>
    `;
  }

  function normalizeWorkshop(w, bucket, dayLabel, studioMap) {
    const dateParts = parseDateParts(w.date, dayLabel);
    const artistIds = Array.isArray(w.artist_id_list) ? w.artist_id_list.filter(Boolean) : [];
    const artistId = artistIds[0] || "";
    const artistImgs = resolveArtistImages(w.artist_image_urls, artistIds);
    const artistImg = artistImgs[0] || "";
    const artistInsta =
      Array.isArray(w.artist_instagram_links) && w.artist_instagram_links[0]
        ? w.artist_instagram_links[0]
        : "";
    const sid = w.studio_id || "";
    const studioImg = sid ? `/api/image/studio/${sid}` : "";
    const studioObj = studioMap && studioMap[sid] ? studioMap[sid] : null;
    const rawStudioName = w.studio_name || (studioObj ? studioObj.name : "") || titleCase(sid);
    const rawArtist = w.by || w.artist || "Guest Choreographer";
    const tiers = parsePriceTiers(w);

    return {
      uuid: w.uuid || `${sid}-${w.song}-${w.date}-${w.time}`,
      bucket,
      song: titleCase(w.song || "Choreography Session"),
      artist: titleCase(rawArtist),
      artistId,
      artistInsta,
      studioId: sid,
      studioName: rawStudioName,
      studioColor: STUDIO_COLORS[sid] || "#e11d48",
      area: (studioObj && studioObj.area) || STUDIO_AREAS[sid] || "Bengaluru",
      city: w.city || (studioObj && studioObj.city) || "bengaluru",
      date: dateParts,
      time: (w.time || "TBA").trim(),
      price: parsePrice(w),
      tiers,
      hasEarlyBird: /early\s*bird/i.test(w.pricing_info || ""),
      paymentLink: w.payment_link || (sid ? `/web/${sid}` : "/"),
      paymentLinkType: w.payment_link_type || "url",
      studioUrl: sid ? `/web/${sid}` : "/",
      artistUrl: artistId ? `/web/artist/${artistId}` : "",
      artistImg,
      artistImgs,
      studioImg,
      choreoLink: w.choreo_insta_link || "",
      timestamp: w.timestamp_epoch || 0,
    };
  }

  function flattenCategorized(json, studioMap) {
    const out = [];
    if (Array.isArray(json)) {
      json.forEach((item) => out.push(normalizeWorkshop(item, "upcoming", "", studioMap)));
    } else if (json && typeof json === "object") {
      (json.this_week || []).forEach((grp) => {
        if (Array.isArray(grp.workshops)) {
          grp.workshops.forEach((item) => out.push(normalizeWorkshop(item, "this_week", grp.day, studioMap)));
        } else {
          out.push(normalizeWorkshop(grp, "this_week", grp.day, studioMap));
        }
      });
      (json.post_this_week || []).forEach((item) => {
        if (Array.isArray(item.workshops)) {
          item.workshops.forEach((sub) => out.push(normalizeWorkshop(sub, "upcoming", item.day, studioMap)));
        } else {
          out.push(normalizeWorkshop(item, "upcoming", "", studioMap));
        }
      });
    }
    out.sort((a, b) => (a.timestamp || 9e12) - (b.timestamp || 9e12));
    return out;
  }

  function buildDates(workshops) {
    const m = new Map();
    workshops.forEach((w) => {
      if (!m.has(w.date.key)) m.set(w.date.key, { ...w.date, count: 0 });
      m.get(w.date.key).count += 1;
    });
    return Array.from(m.values());
  }

  function renderTimelineCard(w, openFnName) {
    return `
      <article class="tl-card" style="--st-color:${esc(w.studioColor)};" tabindex="0" role="button" onclick="${openFnName}('${esc(w.uuid)}')" onkeydown="if(event.key==='Enter'||event.key===' '){event.preventDefault();${openFnName}('${esc(w.uuid)}');}">
        <div class="tl-left">
          <div class="tl-time-row">
            <span class="tl-time tabular">${esc(w.time)}</span>
            ${w.hasEarlyBird ? `<span class="badge-eb">Early Bird</span>` : ""}
            ${w.choreoLink ? `<a class="reel-play-btn" href="${esc(w.choreoLink)}" target="_blank" rel="noopener" onclick="event.stopPropagation()" aria-label="Watch Choreo Reel" title="Watch Choreo Reel"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5.14v13.72a1 1 0 0 0 1.52.85l11-6.86a1 1 0 0 0 0-1.7l-11-6.86A1 1 0 0 0 8 5.14z"/></svg></a>` : ""}
          </div>
          <div class="tl-song">${esc(w.song)}</div>
          <div class="tl-artist">${esc(w.artist)}</div>
          <div class="tl-bottom">
            <span class="tl-studio">
              <img src="${esc(w.studioImg)}" alt="" onerror="this.style.display='none'" />
              <span>${esc(w.studioName)} &middot; ${esc(w.area)}</span>
            </span>
            <span class="tl-sep">|</span>
            <span class="tl-price tabular">${esc(w.price)}</span>
            ${w.tiers.length > 1 ? `<span style="font-size:11.5px;color:var(--ink-3);">${w.tiers.length} tiers</span>` : ""}
            <span class="tl-book-pill">Details &rarr;</span>
          </div>
        </div>
        ${renderArtistThumb(
          w.artistImgs && w.artistImgs.length ? w.artistImgs : (w.artistImg ? [w.artistImg] : []),
          w.artist,
          w.studioImg,
          w.studioName
        )}
      </article>
    `;
  }

  function buildWhatsAppHref(w) {
    const raw = String(w.paymentLink || "").trim();
    if (/^https?:\/\//i.test(raw)) return raw;
    let digits = raw.replace(/[^\d]/g, "");
    if (digits.length === 10) digits = "91" + digits;
    if (!digits) return w.studioUrl || "/";
    const msg = `Hi! I'm interested in registering for ${w.song} by ${w.artist} on ${w.date.longLabel} (${w.time}) at ${w.studioName}. Could you share registration details?`;
    return `https://wa.me/${digits}?text=${encodeURIComponent(msg)}`;
  }

  function renderModalContent(w, closeFnName) {
    let regHref = w.paymentLink;
    let regLabel = `Register Now · ${w.price}`;
    if (w.paymentLinkType === "nachna") {
      regHref = APP_STORE_URL;
      regLabel = `Book in nachna App · ${w.price}`;
    } else if (w.paymentLinkType === "whatsapp") {
      regHref = buildWhatsAppHref(w);
      regLabel = `Register on WhatsApp · ${w.price}`;
    }
    return `
      <div style="display:flex;justify-content:space-between;align-items:flex-start;gap:12px;">
        <div style="display:flex;gap:14px;align-items:center;min-width:0;">
          ${renderArtistThumb(
            w.artistImgs && w.artistImgs.length ? w.artistImgs : (w.artistImg ? [w.artistImg] : []),
            w.artist,
            w.studioImg,
            w.studioName,
            { isModal: true }
          )}
          <div style="min-width:0;">
            <div style="font-size:12px;font-weight:600;color:var(--ink-3);" class="tabular">${esc(w.date.longLabel)} &middot; ${esc(w.time)}</div>
            <h3 id="modalTitle" style="font-size:19px;font-weight:700;letter-spacing:-0.02em;line-height:1.25;margin-top:2px;">${esc(w.song)}</h3>
            <div class="modal-artist-row">
              ${w.artistUrl ? `<a href="${esc(w.artistUrl)}" style="color:inherit;text-decoration:underline;text-underline-offset:3px;">${esc(w.artist)}</a>` : esc(w.artist)}
              ${w.artistInsta ? `<a class="ig-icon-btn ig-sm" href="${esc(w.artistInsta)}" target="_blank" rel="noopener" aria-label="Open ${esc(w.artist)} on Instagram" title="Open ${esc(w.artist)} on Instagram"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2" y="2" width="20" height="20" rx="5" ry="5"/><path d="M16 11.37A4 4 0 1 1 12.63 8 4 4 0 0 1 16 11.37z"/><line x1="17.5" y1="6.5" x2="17.51" y2="6.5"/></svg></a>` : ""}
            </div>
          </div>
        </div>
        <button type="button" class="modal-close" onclick="${closeFnName}()" aria-label="Close">✕</button>
      </div>

      <div style="margin-top:18px;padding:12px 14px;border-radius:12px;background:var(--subtle);display:flex;align-items:center;justify-content:space-between;gap:10px;font-size:13px;">
        <span class="tl-studio">
          <img src="${esc(w.studioImg)}" alt="" />
          <span><strong>${esc(w.studioName)}</strong> &middot; ${esc(w.area)}</span>
        </span>
        <a href="${esc(w.studioUrl)}" style="color:var(--ink);text-decoration:none;font-size:12px;font-weight:600;white-space:nowrap;">Studio page &rarr;</a>
      </div>

      <div class="tier-box">
        <div class="tier-head">
          <span>Pricing</span>
          <span>Direct registration</span>
        </div>
        ${w.tiers.map((t) => `<div class="tier-row tabular">${esc(t)}</div>`).join("")}
      </div>

      <div style="display:flex;gap:8px;margin-top:18px;align-items:center;">
        ${w.choreoLink ? `<a class="reel-play-btn reel-play-lg" href="${esc(w.choreoLink)}" target="_blank" rel="noopener" aria-label="Watch Choreo Reel" title="Watch Choreo Reel"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5.14v13.72a1 1 0 0 0 1.52.85l11-6.86a1 1 0 0 0 0-1.7l-11-6.86A1 1 0 0 0 8 5.14z"/></svg></a>` : ""}
        <a class="btn-black" style="flex:1;height:44px;font-size:14px;" href="${esc(regHref)}" target="_blank" rel="noopener">
          ${esc(regLabel)}
        </a>
        <button type="button" class="btn-outline" style="height:44px;" data-share-url="${esc(w.studioUrl)}" data-share-title="${esc(`${w.song} — ${w.artist}`)}" data-share-text="${esc(`${w.song} by ${w.artist} at ${w.studioName} (${w.date.longLabel}, ${w.time})`)}" onclick="NachnaWeb.shareFromButton(this)">Share</button>
      </div>
    `;
  }

  function _flashCopied(btn) {
    if (!btn) return;
    const prev = btn.dataset.origLabel || btn.textContent;
    btn.dataset.origLabel = prev;
    btn.textContent = "Link copied";
    clearTimeout(btn._copyTimer);
    btn._copyTimer = setTimeout(() => {
      btn.textContent = prev;
    }, 1600);
  }

  function _fallbackCopy(fullUrl, btn) {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
      navigator.clipboard.writeText(fullUrl).then(() => _flashCopied(btn)).catch(() => _execCopy(fullUrl, btn));
      return;
    }
    _execCopy(fullUrl, btn);
  }

  function _execCopy(fullUrl, btn) {
    try {
      const ta = document.createElement("textarea");
      ta.value = fullUrl;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      document.body.removeChild(ta);
      _flashCopied(btn);
    } catch (_) {}
  }

  function shareLink(optsOrUrl, btn) {
    const opts = typeof optsOrUrl === "string" ? { url: optsOrUrl } : (optsOrUrl || {});
    const rawUrl = opts.url || window.location.pathname;
    const full = rawUrl.startsWith("http") ? rawUrl : `${window.location.origin}${rawUrl}`;
    const payload = { url: full };
    if (opts.title) payload.title = opts.title;
    if (opts.text) payload.text = opts.text;

    if (typeof navigator.share === "function") {
      navigator.share(payload).catch((err) => {
        if (err && err.name === "AbortError") return;
        _fallbackCopy(full, btn);
      });
      return;
    }
    _fallbackCopy(full, btn);
  }

  function shareFromButton(btn) {
    if (!btn) return;
    shareLink(
      {
        url: btn.dataset.shareUrl || window.location.pathname,
        title: btn.dataset.shareTitle || document.title,
        text: btn.dataset.shareText || "",
      },
      btn
    );
  }

  function copyLink(url, btn) {
    shareLink({ url, title: document.title }, btn);
  }

  function initials(name) {
    return String(name || "N")
      .trim()
      .split(/\s+/)
      .filter((p) => /[A-Za-z0-9]/.test(p))
      .slice(0, 2)
      .map((p) => p[0].toUpperCase())
      .join("");
  }

  return {
    APP_STORE_URL,
    STUDIO_AREAS,
    STUDIO_COLORS,
    esc,
    titleCase,
    normalizeWorkshop,
    flattenCategorized,
    buildDates,
    renderTimelineCard,
    renderModalContent,
    shareLink,
    shareFromButton,
    copyLink,
    initials,
  };
})();
