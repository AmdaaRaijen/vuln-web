export const esc = (s) =>
  String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

export async function api(url, opts = {}) {
  const res = await fetch(url, {
    headers: { 'Content-Type': 'application/json', ...(opts.headers || {}) },
    ...opts,
  });
  let data = {};
  try {
    data = await res.json();
  } catch (_) {}
  return { ok: res.ok && !!data.ok, status: res.status, data };
}

export function showAlert(el, ok, msg) {
  if (!el) return;
  el.hidden = false;
  el.className = 'alert ' + (ok ? 'alert--ok' : 'alert--err');
  el.textContent = msg;
}

export function applySiteLogo(logoUrl) {
  document.querySelectorAll('.brand-link').forEach((a) => {
    const imgEl = a.querySelector('.brand-logo-img');
    const markEl = a.querySelector('.brand-mark');
    if (logoUrl) {
      if (imgEl) {
        imgEl.src = logoUrl;
      } else if (markEl) {
        const img = document.createElement('img');
        img.src = logoUrl;
        img.alt = 'Logo SMA Nawa Prakarsa';
        img.className = 'brand-logo-img';
        markEl.replaceWith(img);
      }
    } else if (imgEl) {
      const span = document.createElement('span');
      span.className = 'brand-mark';
      span.setAttribute('aria-hidden', 'true');
      imgEl.replaceWith(span);
    }
  });
  const prev = document.getElementById('admin-logo-preview');
  const pathTxt = document.getElementById('admin-logo-path');
  if (prev) prev.src = logoUrl || 'favicon.svg';
  if (pathTxt) pathTxt.textContent = logoUrl || 'Logo bawaan sekolah';
}

export async function loadLogoSetting() {
  const res = await api('/api/public/settings');
  if (res.ok) applySiteLogo(res.data.site_logo || '');
}

export async function requireRoleSession(expectedRole) {
  const res = await api('/api/auth/me');
  if (!res.data || !res.data.authenticated || !res.data.user) {
    window.location.href = '/login';
    return null;
  }
  const user = res.data.user;
  if (expectedRole && user.role !== expectedRole) {
    window.location.href = '/' + user.role;
    return null;
  }
  return user;
}

export function wireWorkspaceShell(user) {
  const nameEl = document.getElementById('ws-user-name');
  const metaEl = document.getElementById('ws-user-meta');
  if (nameEl) nameEl.textContent = user.nama_lengkap;
  if (metaEl) metaEl.textContent = user.email + (user.nomor_induk ? ' · ' + user.nomor_induk : '');

  const sidebar = document.getElementById('ws-sidebar');
  const toggle = document.getElementById('ws-mobile-toggle');
  if (toggle && sidebar) {
    toggle.addEventListener('click', () => sidebar.classList.toggle('is-open'));
  }

  const navBtns = Array.from(document.querySelectorAll('.ws-nav__btn[data-section]'));
  const activateSection = (target, updateHash = false) => {
    const btn = navBtns.find((b) => b.dataset.section === target) || navBtns[0];
    if (!btn) return;
    const activeName = btn.dataset.section;
    navBtns.forEach((b) => b.classList.toggle('is-active', b === btn));
    document.querySelectorAll('.ws-section').forEach((sec) => {
      sec.hidden = sec.id !== 'sec-' + activeName;
    });
    document.querySelectorAll('.materi-reader').forEach((reader) => {
      reader.hidden = true;
    });
    const titleEl = document.getElementById('ws-page-title');
    if (titleEl && btn.dataset.title) titleEl.textContent = btn.dataset.title;
    if (updateHash && window.location.hash !== '#' + activeName) {
      history.pushState(null, '', '#' + activeName);
    }
    if (sidebar) sidebar.classList.remove('is-open');
    window.scrollTo(0, 0);
  };

  navBtns.forEach((btn) => {
    btn.addEventListener('click', (e) => {
      e.preventDefault();
      activateSection(btn.dataset.section, true);
    });
  });

  window.addEventListener('hashchange', () => {
    const hash = window.location.hash.replace(/^#/, '');
    if (hash) activateSection(hash, false);
  });

  const initialHash = window.location.hash.replace(/^#/, '');
  activateSection(initialHash || (navBtns[0] && navBtns[0].dataset.section), false);

  const logoutBtn = document.getElementById('ws-logout-btn');
  if (logoutBtn) {
    logoutBtn.addEventListener('click', async () => {
      await api('/api/auth/logout', { method: 'POST' });
      window.location.href = '/login';
    });
  }
}

export function bindProfileForm(user, onUpdated) {
  const fill = (u) => {
    document.getElementById('prof-nama').value = u.nama_lengkap || '';
    document.getElementById('prof-email').value = u.email || '';
    document.getElementById('prof-telepon').value = u.telepon || '';
    document.getElementById('prof-alamat').value = u.alamat || '';
    document.getElementById('prof-bio').value = u.bio || '';
    const idEl = document.getElementById('prof-identity');
    if (idEl) {
      idEl.textContent =
        'Username: ' + u.username +
        (u.nomor_induk ? ' · No. Induk: ' + u.nomor_induk : '') +
        (u.nama_kelas ? ' · Kelas: ' + u.nama_kelas : '');
    }
  };
  fill(user);

  const form = document.getElementById('profile-form');
  if (!form) return;
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const fb = document.getElementById('prof-feedback');
    const res = await api('/api/profile', {
      method: 'PUT',
      body: JSON.stringify({
        nama_lengkap: document.getElementById('prof-nama').value.trim(),
        email: document.getElementById('prof-email').value.trim(),
        telepon: document.getElementById('prof-telepon').value.trim(),
        alamat: document.getElementById('prof-alamat').value.trim(),
        bio: document.getElementById('prof-bio').value.trim(),
        current_password: document.getElementById('prof-cur-pass').value,
        new_password: document.getElementById('prof-new-pass').value,
      }),
    });
    if (!res.ok) {
      showAlert(fb, false, res.data.error || 'Gagal menyimpan profil.');
      return;
    }
    document.getElementById('prof-cur-pass').value = '';
    document.getElementById('prof-new-pass').value = '';
    fill(res.data.user);
    const nameEl = document.getElementById('ws-user-name');
    const metaEl = document.getElementById('ws-user-meta');
    if (nameEl) nameEl.textContent = res.data.user.nama_lengkap;
    if (metaEl) metaEl.textContent = res.data.user.email + (res.data.user.nomor_induk ? ' · ' + res.data.user.nomor_induk : '');
    showAlert(fb, true, res.data.message || 'Profil berhasil diperbarui.');
    if (onUpdated) onUpdated(res.data.user);
  });
}
