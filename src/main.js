import { createClient } from '@supabase/supabase-js';

const authScreen = document.querySelector('#auth-screen');
const marketingScreen = document.querySelector('#marketing-site');
const authForm = document.querySelector('#auth-form');
const authMessage = document.querySelector('#auth-message');
const appShell = document.querySelector('.app');
const signOutButton = document.querySelector('#signout-button');
const modeSelect = document.querySelector('#auth-mode');
const nameField = document.querySelector('#auth-name-wrap');
const submitButton = authForm.querySelector('button[type="submit"]');

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL;
const supabasePublishableKey = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;

function showMessage(message, isError = false) {
  authMessage.textContent = message;
  authMessage.dataset.kind = isError ? 'error' : 'info';
}

function setMode() {
  const signingUp = modeSelect.value === 'signup';
  nameField.hidden = !signingUp;
  submitButton.textContent = signingUp ? 'Create supplier account' : 'Sign in';
}

modeSelect.addEventListener('change', setMode);
setMode();
function showAuth(mode = 'signin') {
  marketingScreen.hidden = true;
  authScreen.hidden = false;
  modeSelect.value = mode;
  setMode();
  document.querySelector('#auth-email').focus();
}
document.querySelector('#marketing-sign-in')?.addEventListener('click', () => showAuth('signin'));
document.querySelector('#marketing-start')?.addEventListener('click', () => showAuth('signup'));
document.querySelector('#marketing-start-main')?.addEventListener('click', () => showAuth('signup'));
document.querySelector('#marketing-start-bottom')?.addEventListener('click', () => showAuth('signup'));
document.querySelector('#auth-back')?.addEventListener('click', () => { authScreen.hidden = true; marketingScreen.hidden = false; });

if (!supabaseUrl || !supabasePublishableKey) {
  showMessage('The application is not configured yet. Add VITE_SUPABASE_URL and VITE_SUPABASE_PUBLISHABLE_KEY to the local environment.', true);
  marketingScreen.hidden = true;
  authScreen.hidden = false;
  appShell.hidden = true;
} else {
  const supabase = createClient(supabaseUrl, supabasePublishableKey, {
    auth: { autoRefreshToken: true, persistSession: true, detectSessionInUrl: true },
  });

  let mountedUserId = null;
  let mountPromise = null;

  async function mountSession(session) {
    const user = session?.user;
    if (!user) {
      mountedUserId = null;
      appShell.hidden = true;
      authScreen.hidden = true;
      marketingScreen.hidden = false;
      return;
    }
    if (mountedUserId === user.id) return;
    if (mountPromise) await mountPromise;
    mountedUserId = user.id;
    marketingScreen.hidden = true;
    authScreen.hidden = true;
    appShell.hidden = false;
    mountPromise = import('../app.js').catch(() => undefined);
    // app.js registers the workspace application bootstrap on window.
    await mountPromise;
    if (typeof window.startProofPortApp !== 'function') {
      mountedUserId = null;
      appShell.hidden = true;
      authScreen.hidden = false;
      showMessage('The application bundle could not be started. Refresh this page and check the browser console.', true);
      return;
    }
    try {
      await window.startProofPortApp(supabase, user);
    } catch (error) {
      mountedUserId = null;
      appShell.hidden = true;
      authScreen.hidden = false;
      showMessage(error?.message || 'Could not open your supplier workspace.', true);
    }
  }

  authForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    const email = document.querySelector('#auth-email').value.trim().toLowerCase();
    const password = document.querySelector('#auth-password').value;
    const displayName = document.querySelector('#auth-name').value.trim();
    const signingUp = modeSelect.value === 'signup';
    if (!email || password.length < 8) {
      showMessage('Enter a valid email address and a password of at least 8 characters.', true);
      return;
    }
    submitButton.disabled = true;
    showMessage(signingUp ? 'Creating your account…' : 'Signing in…');
    try {
      const result = signingUp
        ? await supabase.auth.signUp({ email, password, options: { data: { full_name: displayName.slice(0, 100) } } })
        : await supabase.auth.signInWithPassword({ email, password });
      if (result.error) throw result.error;
      if (result.data.session) {
        await mountSession(result.data.session);
      } else {
        showMessage('Account created. Check your email to confirm the address, then sign in.');
        modeSelect.value = 'signin';
        setMode();
      }
    } catch (error) {
      showMessage(error?.message || 'Authentication failed. Please try again.', true);
    } finally {
      submitButton.disabled = false;
    }
  });

  signOutButton.addEventListener('click', async () => {
    signOutButton.disabled = true;
    const { error } = await supabase.auth.signOut();
    signOutButton.disabled = false;
    if (error) showMessage(error.message, true);
    else window.location.reload();
  });

  supabase.auth.onAuthStateChange((_event, session) => {
    // Avoid starting app work in the auth callback; defer it to the next microtask.
    queueMicrotask(() => mountSession(session));
  });

  supabase.auth.getSession().then(({ data, error }) => {
    if (error) showMessage(error.message, true);
    return mountSession(data?.session);
  }).catch((error) => showMessage(error?.message || 'Could not restore your sign-in session.', true));
}