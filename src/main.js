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
const forgotPasswordButton = document.querySelector('#auth-forgot-password');
const recoveryForm = document.querySelector('#auth-recovery-form');
const recoveryBackButton = document.querySelector('#auth-recovery-back');
const recoverySubmitButton = recoveryForm.querySelector('button[type="submit"]');

let passwordRecoveryMode = false;
let recoverySession = null;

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
  forgotPasswordButton.hidden = signingUp || passwordRecoveryMode;
}

function showPasswordRecovery(session) {
  passwordRecoveryMode = true;
  recoverySession = session || null;
  marketingScreen.hidden = true;
  authScreen.hidden = false;
  appShell.hidden = true;
  authForm.hidden = true;
  forgotPasswordButton.hidden = true;
  recoveryForm.hidden = false;
  document.querySelector('#auth-title').textContent = 'Choose a new password.';
  document.querySelector('#auth-password').value = '';
  document.querySelector('#auth-new-password').value = '';
  document.querySelector('#auth-confirm-password').value = '';
  showMessage('Enter a new password for your ProofPort account.');
  document.querySelector('#auth-new-password').focus();
}

function leavePasswordRecovery() {
  passwordRecoveryMode = false;
  recoverySession = null;
  recoveryForm.hidden = true;
  authForm.hidden = false;
  document.querySelector('#auth-title').textContent = 'Your supplier workspace.';
  modeSelect.value = 'signin';
  setMode();
}

modeSelect.addEventListener('change', setMode);
setMode();
function showAuth(mode = 'signin') {
  passwordRecoveryMode = false;
  recoverySession = null;
  recoveryForm.hidden = true;
  authForm.hidden = false;
  document.querySelector('#auth-title').textContent = 'Your supplier workspace.';
  marketingScreen.hidden = true;
  authScreen.hidden = false;
  modeSelect.value = mode;
  setMode();
  const configured = Boolean(supabaseUrl && supabasePublishableKey);
  submitButton.disabled = !configured;
  if (!configured) {
    showMessage('Account access is unavailable in this preview. You can still explore ProofPort; sign-in and account creation require a configured environment.');
  } else {
    showMessage('');
    document.querySelector('#auth-email').focus();
  }
}
document.querySelector('#marketing-sign-in')?.addEventListener('click', () => showAuth('signin'));
document.querySelector('#marketing-start')?.addEventListener('click', () => showAuth('signup'));
document.querySelector('#marketing-start-main')?.addEventListener('click', () => showAuth('signup'));
document.querySelector('#marketing-start-bottom')?.addEventListener('click', () => showAuth('signup'));
document.querySelector('#auth-back')?.addEventListener('click', () => { authScreen.hidden = true; marketingScreen.hidden = false; });

if (!supabaseUrl || !supabasePublishableKey) {
  // Keep the public product site available in unconfigured local/preview builds.
  // Authentication is clearly disabled until the environment is configured.
  marketingScreen.hidden = false;
  authScreen.hidden = true;
  appShell.hidden = true;
} else {
  const supabase = createClient(supabaseUrl, supabasePublishableKey, {
    auth: { autoRefreshToken: true, persistSession: true, detectSessionInUrl: true },
  });

  let mountedUserId = null;
  let mountPromise = null;

  async function mountSession(session) {
    if (passwordRecoveryMode) return;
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

  forgotPasswordButton.addEventListener('click', async () => {
    const email = document.querySelector('#auth-email').value.trim().toLowerCase();
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      showMessage('Enter the email address for your account first.', true);
      document.querySelector('#auth-email').focus();
      return;
    }
    forgotPasswordButton.disabled = true;
    showMessage('Requesting a password-reset email…');
    try {
      const { error } = await supabase.auth.resetPasswordForEmail(email, {
        redirectTo: window.location.origin,
      });
      if (error) throw error;
      showMessage('If an account exists for that address, a password-reset email has been sent. Check your inbox.');
    } catch (error) {
      showMessage(error?.message || 'Could not request a password-reset email. Please try again.', true);
    } finally {
      forgotPasswordButton.disabled = false;
    }
  });

  recoveryBackButton.addEventListener('click', () => {
    leavePasswordRecovery();
    showMessage('Sign in with your new password, or request another reset email.');
  });

  recoveryForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    const password = document.querySelector('#auth-new-password').value;
    const confirmation = document.querySelector('#auth-confirm-password').value;
    if (password.length < 8) {
      showMessage('Your new password must contain at least 8 characters.', true);
      return;
    }
    if (password !== confirmation) {
      showMessage('The password confirmation does not match.', true);
      return;
    }
    if (!passwordRecoveryMode || !recoverySession) {
      showMessage('Open the password-reset link from your email before saving a new password.', true);
      return;
    }
    recoverySubmitButton.disabled = true;
    showMessage('Updating your password…');
    try {
      const { error } = await supabase.auth.updateUser({ password });
      if (error) throw error;
      leavePasswordRecovery();
      const { data, error: sessionError } = await supabase.auth.getSession();
      if (sessionError) throw sessionError;
      if (data?.session) {
        showMessage('Password updated. Opening your supplier workspace…');
        await mountSession(data.session);
      } else {
        showMessage('Password updated. Sign in using your new password.');
      }
      document.querySelector('#auth-password').value = '';
    } catch (error) {
      showMessage(error?.message || 'Could not update your password. Request a new reset email and try again.', true);
    } finally {
      recoverySubmitButton.disabled = false;
    }
  });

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

  supabase.auth.onAuthStateChange((event, session) => {
    if (event === 'PASSWORD_RECOVERY') {
      showPasswordRecovery(session);
      return;
    }
    // Avoid starting app work in the auth callback; defer it to the next microtask.
    queueMicrotask(() => mountSession(session));
  });

  supabase.auth.getSession().then(({ data, error }) => {
    if (error) showMessage(error.message, true);
    return mountSession(data?.session);
  }).catch((error) => showMessage(error?.message || 'Could not restore your sign-in session.', true));
}