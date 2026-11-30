
/* SUPABASE CONFIGURATION
   შეცვალე ეს ორი მნიშვნელობა შენი Supabase პროექტის მონაცემებით.
   არასოდეს ჩასვა service_role გასაღები საჯარო HTML ფაილში.
*/

const SUPABASE_URL = "YOUR_SUPABASE_PROJECT_URL";
const SUPABASE_ANON_KEY = "YOUR_SUPABASE_ANON_KEY";

const supabaseReady =
  SUPABASE_URL.startsWith("https://") &&
  SUPABASE_ANON_KEY !== "YOUR_SUPABASE_ANON_KEY";

const sb = supabaseReady && window.supabase
  ? window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY)
  : null;

/* GENERAL */

const $ = id => document.getElementById(id);

function toast(message) {
  const el = $("toast");
  el.textContent = message;
  el.classList.add("show");
  window.clearTimeout(toast.timer);
  toast.timer = window.setTimeout(() => el.classList.remove("show"), 2500);
}

function normalizePhone(value) {
  let phone = value.replace(/[^\d+]/g, "");
  if (phone.startsWith("00")) phone = "+" + phone.slice(2);
  if (phone.startsWith("5") && phone.length === 9) phone = "+995" + phone;
  if (phone.startsWith("995")) phone = "+" + phone;
  return phone;
}

function validEmail(value) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function escapeHTML(value) {
  return String(value ?? "").replace(/[&<>"']/g, char => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;"
  })[char]);
}

function showMessage(message, error = false) {
  const el = $("authMessage");
  el.textContent = message;
  el.classList.toggle("error", error);
  el.classList.add("show");
}

function clearMessage() {
  $("authMessage").classList.remove("show", "error");
}

function setBusy(busy) {
  $("authSubmit").disabled = busy;
  $("authSubmit").textContent = busy ? "მოითმინე..." : submitLabel();
}

function readStorage(key, fallback = []) {
  try {
    const value = JSON.parse(localStorage.getItem(key) || "null");
    return Array.isArray(value) ? value : fallback;
  } catch {
    return fallback;
  }
}

/* CART */

const PRODUCT = {
  id: "outin",
  name: "OutIn Nano",
  price: 499
};

let cart = readStorage("cw_cart");
let favorites = readStorage("cw_favorites");

function saveCart() {
  localStorage.setItem("cw_cart", JSON.stringify(cart));
  renderCart();
}

function addToCart() {
  const item = cart.find(x => x.id === PRODUCT.id);

  if (item) item.quantity++;
  else cart.push({ ...PRODUCT, quantity: 1 });

  saveCart();
  toast("პროდუქტი დაემატა კალათაში");
}

function quantityChange(id, amount) {
  const item = cart.find(x => x.id === id);
  if (!item) return;

  item.quantity += amount;

  if (item.quantity < 1) {
    cart = cart.filter(x => x.id !== id);
  }

  saveCart();
}

function renderCart() {
  const count = cart.reduce((sum, x) => sum + x.quantity, 0);
  const total = cart.reduce((sum, x) => sum + x.price * x.quantity, 0);

  $("cartCount").textContent = count;
  $("cartTotal").textContent = total.toLocaleString("ka-GE") + " ₾";

  if (!cart.length) {
    $("cartItems").innerHTML = '<div class="empty">შენი კალათა ჯერ ცარიელია.</div>';
    $("checkoutBtn").disabled = true;
    $("checkoutBtn").style.opacity = ".5";
    return;
  }

  $("checkoutBtn").disabled = false;
  $("checkoutBtn").style.opacity = "1";

  $("cartItems").innerHTML = cart.map(item => `
    <div class="cart-item">
      <div class="cart-item-media" aria-hidden="true"></div>
      <div>
        <h4>${escapeHTML(item.name)}</h4>
        <p>${Number(item.price).toLocaleString("ka-GE")} ₾</p>
        <div class="quantity">
          <button type="button" data-minus="${escapeHTML(item.id)}" aria-label="რაოდენობის შემცირება">−</button>
          <span>${Number(item.quantity)}</span>
          <button type="button" data-plus="${escapeHTML(item.id)}" aria-label="რაოდენობის გაზრდა">+</button>
        </div>
      </div>
      <button class="remove" type="button" data-remove="${escapeHTML(item.id)}">წაშლა</button>
    </div>
  `).join("");

  $("cartItems").querySelectorAll("[data-minus]").forEach(button => {
    button.onclick = () => quantityChange(button.dataset.minus, -1);
  });

  $("cartItems").querySelectorAll("[data-plus]").forEach(button => {
    button.onclick = () => quantityChange(button.dataset.plus, 1);
  });

  $("cartItems").querySelectorAll("[data-remove]").forEach(button => {
    button.onclick = () => {
      cart = cart.filter(item => item.id !== button.dataset.remove);
      saveCart();
    };
  });
}

function openCart() {
  $("overlay").classList.add("show");
  $("cartDrawer").classList.add("show");
}

function closeCart() {
  $("overlay").classList.remove("show");
  $("cartDrawer").classList.remove("show");
}

$("cartBtn").onclick = openCart;
$("closeCart").onclick = closeCart;
$("overlay").onclick = closeCart;

$("checkoutBtn").onclick = () => {
  toast("შეკვეთის რეალური გაფორმება შემდეგ ეტაპზე დაემატება");
};

document.querySelectorAll("[data-add]").forEach(button => {
  button.onclick = addToCart;
});

document.querySelectorAll("[data-fav]").forEach(button => {
  const id = button.dataset.fav;

  if (favorites.includes(id)) button.classList.add("active");

  button.onclick = () => {
    if (favorites.includes(id)) {
      favorites = favorites.filter(item => item !== id);
      button.classList.remove("active");
      toast("რჩეულებიდან წაიშალა");
    } else {
      favorites.push(id);
      button.classList.add("active");
      toast("დაემატა რჩეულებში");
    }

    localStorage.setItem("cw_favorites", JSON.stringify(favorites));
  };
});

renderCart();

/* AUTHENTICATION UI */

let authView = "login";
let authMethod = "phone";
let authMode = "normal";
let currentSession = null;

function submitLabel() {
  if (authMode === "forgot") return "აღდგენის გაგრძელება";
  if (authMode === "otp-verify") return "კოდის დადასტურება";
  if (authMode === "otp-send") return "SMS კოდის მიღება";
  if (authMode === "new-password") return "პაროლის შეცვლა";
  if (authView === "register") return "ანგარიშის შექმნა";
  return "შესვლა";
}

function updateAuthUI() {
  const isRegister = authView === "register";
  const isForgot = authMode === "forgot";
  const isOtpVerify = authMode === "otp-verify";
  const isOtpSend = authMode === "otp-send";
  const isNewPassword = authMode === "new-password";
  const isOtp = authMethod === "otp";

  $("authTabs").hidden = isForgot || isOtpVerify || isNewPassword;
  $("methodTabs").hidden = isForgot || isOtpVerify || isNewPassword;
  $("nameField").hidden = !isRegister || isForgot || isOtpVerify;
  $("passwordField").hidden = isForgot || isOtp || isOtpVerify;
  $("confirmField").hidden = (!isRegister && !isNewPassword) || isForgot || isOtp;
  $("otpField").hidden = !isOtpVerify;
  $("authLinks").hidden = isRegister || isForgot || isOtpVerify || isOtpSend || isNewPassword;
  $("authDivider").hidden = isForgot || isOtpVerify || isOtpSend || isNewPassword;
  $("googleBtn").hidden = isForgot || isOtpVerify || isOtpSend || isNewPassword;

  $("authTitle").textContent =
    isForgot ? "პაროლის აღდგენა" :
    isOtpVerify ? "დაადასტურე ნომერი" :
    isOtpSend ? "შესვლა SMS კოდით" :
    isNewPassword ? "ახალი პაროლი" :
    isRegister ? "შექმენი ანგარიში" : "მოგესალმები.";

  $("authDescription").textContent =
    isForgot ? "მიუთითე შენი ელფოსტა ან ტელეფონის ნომერი პაროლის აღსადგენად." :
    isOtpVerify ? "შეიყვანე SMS-ით მიღებული ერთჯერადი კოდი." :
    isOtpSend ? "გამოგიგზავნით ერთჯერად კოდს ტელეფონის ნომერზე." :
    isNewPassword ? "შექმენი ახალი უსაფრთხო პაროლი." :
    isRegister ? "შექმენი COFFEEWAY ანგარიში და მართე შენი შეკვეთები." :
    "შედი შენს ანგარიშში და განაგრძე COFFEEWAY-ის გამოცდილება.";

  $("identityLabel").textContent =
    authMethod === "email" ? "ელფოსტა" : "ტელეფონის ნომერი";

  $("authIdentity").type = authMethod === "email" ? "email" : "tel";
  $("authIdentity").placeholder =
    authMethod === "email" ? "name@example.com" : "+995 5XX XX XX XX";

  $("authPassword").autocomplete = isRegister ? "new-password" : "current-password";
  $("authSubmit").textContent = submitLabel();

  document.querySelectorAll("[data-view]").forEach(button => {
    button.classList.toggle("active", button.dataset.view === authView);
  });

  document.querySelectorAll("[data-method]").forEach(button => {
    button.classList.toggle("active", button.dataset.method === authMethod);
  });

  clearMessage();
}

function setAuthView(view) {
  authView = view;

  if (authMethod === "otp" && view === "register") {
    authMethod = "phone";
  }

  authMode = "normal";
  $("authForm").reset();
  updateAuthUI();
}

function setAuthMethod(method) {
  if (method === "otp" && authView === "register") {
    authView = "login";
  }

  authMethod = method;
  authMode = method === "otp" ? "otp-send" : "normal";
  $("authForm").reset();
  updateAuthUI();
}

document.querySelectorAll("[data-view]").forEach(button => {
  button.onclick = () => setAuthView(button.dataset.view);
});

document.querySelectorAll("[data-method]").forEach(button => {
  button.onclick = () => setAuthMethod(button.dataset.method);
});

$("forgotBtn").onclick = () => {
  authMode = "forgot";
  updateAuthUI();
};

$("sendOtpBtn").onclick = () => {
  authMethod = "phone";
  authMode = "otp-send";
  updateAuthUI();
};

$("authIdentity").addEventListener("input", clearMessage);

function toggleInput(inputId, buttonId) {
  const input = $(inputId);
  const button = $(buttonId);
  const visible = input.type === "password";

  input.type = visible ? "text" : "password";
  button.textContent = visible ? "დამალვა" : "ჩვენება";
}

$("togglePassword").onclick = () => {
  toggleInput("authPassword", "togglePassword");
};

$("toggleConfirm").onclick = () => {
  toggleInput("authConfirm", "toggleConfirm");
};

/* AUTH HELPERS */

function getIdentity() {
  const value = $("authIdentity").value.trim();

  if (authMethod === "email") {
    if (!validEmail(value)) {
      throw new Error("შეიყვანე სწორი ელფოსტის მისამართი.");
    }
    return value.toLowerCase();
  }

  const phone = normalizePhone(value);

  if (!/^\+[1-9]\d{7,14}$/.test(phone)) {
    throw new Error("შეიყვანე სწორი ტელეფონის ნომერი საერთაშორისო ფორმატით.");
  }

  return phone;
}

function requireSupabase() {
  if (!sb) {
    throw new Error("ავტორიზაციის ჩასართავად ჯერ Supabase-ის მისამართი და საჯარო გასაღები უნდა შეიყვანო.");
  }
}

async function sendPhoneOtp(phone, shouldCreateUser = false) {
  const { error } = await sb.auth.signInWithOtp({
    phone,
    options: { shouldCreateUser }
  });

  if (error) throw error;
}

async function verifyPhoneOtp(phone, token, type = "sms") {
  const { data, error } = await sb.auth.verifyOtp({
    phone,
    token,
    type
  });

  if (error) throw error;
  return data;
}

/* AUTH SUBMIT */

$("authForm").addEventListener("submit", async event => {
  event.preventDefault();
  clearMessage();

  try {
    requireSupabase();
    setBusy(true);

    const identity = getIdentity();

    if (authMode === "forgot" && authMethod === "email") {
      const { error } = await sb.auth.resetPasswordForEmail(identity, {
        redirectTo: window.location.origin + window.location.pathname
      });

      if (error) throw error;

      showMessage("პაროლის აღდგენის ბმული გამოგზავნილია ელფოსტაზე.");
      return;
    }

    if (authMode === "forgot" && authMethod === "phone") {
      await sendPhoneOtp(identity, false);

      authMode = "otp-verify";
      authView = "forgot";

      $("authDescription").textContent =
        "შეიყვანე მიღებული SMS კოდი. კოდის დადასტურების შემდეგ შეძლებ ახალი პაროლის დაყენებას.";
      $("authTitle").textContent = "დაადასტურე ნომერი";
      $("authTabs").hidden = true;
      $("methodTabs").hidden = true;
      $("nameField").hidden = true;
      $("passwordField").hidden = true;
      $("confirmField").hidden = true;
      $("otpField").hidden = false;
      $("authLinks").hidden = true;
      $("authDivider").hidden = true;
      $("googleBtn").hidden = true;
      $("authSubmit").textContent = "კოდის დადასტურება";

      showMessage("SMS კოდი გამოგზავნილია.");
      return;
    }

    if (authMode === "otp-verify") {
      const token = $("authOtp").value.trim();

      if (!token) throw new Error("შეიყვანე SMS კოდი.");

      const result = await verifyPhoneOtp(identity, token);

      if (authView === "register") {
        showMessage("ტელეფონი დადასტურებულია. ანგარიში შექმნილია.");
      } else if (authView === "login") {
        showMessage("შესვლა წარმატებულია.");
      } else {
        authMode = "new-password";
        $("authTitle").textContent = "ახალი პაროლი";
        $("authDescription").textContent = "შექმენი ახალი უსაფრთხო პაროლი.";
        $("otpField").hidden = true;
        $("passwordField").hidden = false;
        $("confirmField").hidden = false;
        $("authSubmit").textContent = "პაროლის შეცვლა";
        showMessage("ნომერი დადასტურებულია.");
        return;
      }

      if (result.session) {
        currentSession = result.session;
        updateAccountUI();
        setTimeout(closeAuth, 1000);
      }

      return;
    }

    if (authMode === "otp-send" || authMethod === "otp") {
      await sendPhoneOtp(identity, false);

      authMode = "otp-verify";
      authView = "login";

      $("authTabs").hidden = true;
      $("methodTabs").hidden = true;
      $("passwordField").hidden = true;
      $("otpField").hidden = false;
      $("authLinks").hidden = true;
      $("authDivider").hidden = true;
      $("googleBtn").hidden = true;
      $("authTitle").textContent = "შეიყვანე SMS კოდი";
      $("authDescription").textContent = "ერთჯერადი კოდი გამოგზავნილია შენს ნომერზე.";
      $("authSubmit").textContent = "კოდის დადასტურება";

      showMessage("SMS კოდი გამოგზავნილია.");
      return;
    }

    if (authMode === "new-password") {
      const password = $("authPassword").value;
      const confirm = $("authConfirm").value;

      if (password.length < 8) {
        throw new Error("პაროლი მინიმუმ 8 სიმბოლოს უნდა შეიცავდეს.");
      }

      if (password !== confirm) {
        throw new Error("პაროლები ერთმანეთს არ ემთხვევა.");
      }

      const { error } = await sb.auth.updateUser({ password });

      if (error) throw error;

      authMode = "normal";
      showMessage("პაროლი წარმატებით შეიცვალა.");
      return;
    }

    const password = $("authPassword").value;

    if (password.length < 8) {
      throw new Error("პაროლი მინიმუმ 8 სიმბოლოს უნდა შეიცავდეს.");
    }

    /* REGISTRATION */

    if (authView === "register") {
      if (password !== $("authConfirm").value) {
        throw new Error("პაროლები ერთმანეთს არ ემთხვევა.");
      }

      const name = $("authName").value.trim();

      if (!name) throw new Error("შეიყვანე სახელი და გვარი.");

      if (authMethod === "phone") {
        const { data, error } = await sb.auth.signUp({
          phone: identity,
          password,
          options: {
            data: { full_name: name }
          }
        });

        if (error) throw error;

        if (data.session) {
          currentSession = data.session;
          updateAccountUI();
          showMessage("ანგარიში შეიქმნა.");
        } else {
          authMode = "otp-verify";
          authView = "register";

          $("authTabs").hidden = true;
          $("methodTabs").hidden = true;
          $("nameField").hidden = true;
          $("passwordField").hidden = true;
          $("confirmField").hidden = true;
          $("otpField").hidden = false;
          $("authLinks").hidden = true;
          $("authDivider").hidden = true;
          $("googleBtn").hidden = true;
          $("authTitle").textContent = "დაადასტურე ტელეფონი";
          $("authDescription").textContent = "შეიყვანე რეგისტრაციისას მიღებული SMS კოდი.";
          $("authSubmit").textContent = "კოდის დადასტურება";

          showMessage("დადასტურების კოდი გამოგზავნილია.");
        }
      } else {
        const { data, error } = await sb.auth.signUp({
          email: identity,
          password,
          options: {
            data: { full_name: name },
            emailRedirectTo: window.location.origin + window.location.pathname
          }
        });

        if (error) throw error;

        if (data.session) {
          currentSession = data.session;
          updateAccountUI();
        }

        showMessage("რეგისტრაცია წარმატებულია. თუ ელფოსტის დადასტურება ჩართულია, შეამოწმე შენი ფოსტა.");
      }

      return;
    }

    /* LOGIN */

    if (authMethod === "phone") {
      const { data, error } = await sb.auth.signInWithPassword({
        phone: identity,
        password
      });

      if (error) throw error;
      currentSession = data.session;
    } else {
      const { data, error } = await sb.auth.signInWithPassword({
        email: identity,
        password
      });

      if (error) throw error;
      currentSession = data.session;
    }

    updateAccountUI();
    showMessage("შესვლა წარმატებულია.");
    setTimeout(closeAuth, 900);

  } catch (error) {
    showMessage(error.message || "მოხდა შეცდომა. სცადე ხელახლა.", true);
  } finally {
    setBusy(false);
  }
});

/* GOOGLE LOGIN */

$("googleBtn").onclick = async () => {
  try {
    requireSupabase();

    const { error } = await sb.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: window.location.origin + window.location.pathname
      }
    });

    if (error) throw error;
  } catch (error) {
    showMessage(error.message, true);
  }
};

/* ACCOUNT SESSION */

function updateAccountUI() {
  const user = currentSession?.user;

  $("accountLabel").textContent = user
    ? (user.user_metadata?.full_name || "ჩემი ანგარიში")
    : "ანგარიში";

  if (!user) return;

  const name = user.user_metadata?.full_name || "მომხმარებელი";
  const contact = user.email || user.phone || "";

  $("authContent").innerHTML = `
    <div class="account-state">
      <div class="account-avatar">${escapeHTML(name.trim().charAt(0).toUpperCase())}</div>
      <h2>გამარჯობა, ${escapeHTML(name)}</h2>
      <p>${escapeHTML(contact)}</p>
      <button class="auth-submit" id="logoutBtn" type="button">ანგარიშიდან გასვლა</button>
    </div>
  `;

  $("logoutBtn").onclick = async () => {
    try {
      const { error } = await sb.auth.signOut();

      if (error) throw error;

      currentSession = null;
      $("accountLabel").textContent = "ანგარიში";
      closeAuth();
      toast("ანგარიშიდან გამოხვედი");
      location.reload();
    } catch (error) {
      toast(error.message || "გასვლისას შეცდომა მოხდა");
    }
  };
}

function openAuth() {
  $("authModal").classList.add("show");

  if (currentSession?.user) {
    updateAccountUI();
  } else {
    updateAuthUI();
  }
}

function closeAuth() {
  $("authModal").classList.remove("show");
}

$("accountBtn").onclick = openAuth;
$("closeAuth").onclick = closeAuth;

$("authModal").addEventListener("click", event => {
  if (event.target === $("authModal")) closeAuth();
});

/* SESSION RESTORE AND PASSWORD RECOVERY */

async function initAuth() {
  if (!sb) return;

  try {
    const { data, error } = await sb.auth.getSession();

    if (error) throw error;

    currentSession = data.session;

    if (currentSession) updateAccountUI();

    sb.auth.onAuthStateChange((event, session) => {
      currentSession = session;

      if (session) updateAccountUI();

      if (event === "PASSWORD_RECOVERY") {
        openAuth();

        $("authContent").innerHTML = `
          <h2>ახალი პაროლი</h2>
          <p class="auth-description">შექმენი ახალი პაროლი შენი ანგარიშისთვის.</p>
          <form id="newPasswordForm">
            <div class="field">
              <label for="newPassword">ახალი პაროლი</label>
              <input id="newPassword" type="password" minlength="8" required>
            </div>
            <div class="field">
              <label for="newPasswordConfirm">გაიმეორე პაროლი</label>
              <input id="newPasswordConfirm" type="password" minlength="8" required>
            </div>
            <button class="auth-submit" type="submit">პაროლის შეცვლა</button>
          </form>
        `;

        $("newPasswordForm").onsubmit = async event => {
          event.preventDefault();

          const password1 = $("newPassword").value;
          const password2 = $("newPasswordConfirm").value;

          if (password1.length < 8) {
            return toast("პაროლი მინიმუმ 8 სიმბოლო უნდა იყოს");
          }

          if (password1 !== password2) {
            return toast("პაროლები არ ემთხვევა");
          }

          const { error } = await sb.auth.updateUser({ password: password1 });

          if (error) {
            toast(error.message);
          } else {
            toast("პაროლი შეიცვალა");
            closeAuth();
          }
        };
      }
    });
  } catch (error) {
    console.error("Supabase session error:", error);
  }
}

initAuth();

/* PRODUCT SEARCH */

const searchPanel = $("searchPanel");
const searchBackdrop = $("searchBackdrop");
const searchInput = $("searchInput");
const searchResults = $("searchResults");

const productFilterButtons = [...document.querySelectorAll("[data-filter]")];
const productGrid = document.querySelector("#products .products");
const productCards = [...document.querySelectorAll("#products [data-product]")];

productFilterButtons.forEach(button => {
  button.addEventListener("click", () => {
    const selected = button.dataset.filter;
    const isComingSoon = ["accessories", "coffee", "packages"].includes(selected);

    productFilterButtons.forEach(item => {
      const active = item === button;
      item.classList.toggle("active", active);
      item.setAttribute("aria-pressed", String(active));
    });

    const visibleCards = productCards.filter(card => {
      const visible = !isComingSoon && (selected === "all" || card.dataset.category === selected);
      card.hidden = !visible;
      return visible;
    });

    const comingSoonMessage = $("productsComingSoon");
    if (comingSoonMessage) comingSoonMessage.hidden = !isComingSoon;
    productGrid.classList.toggle("is-filtered-single", !isComingSoon && visibleCards.length === 1);
  });
});


function openSearch() {
  searchPanel.classList.add("show");
  searchBackdrop.classList.add("show");
  document.body.style.overflow = "hidden";
  setTimeout(() => searchInput.focus(), 100);
  renderSearchResults(searchInput.value);
}

function closeSearch() {
  searchPanel.classList.remove("show");
  searchBackdrop.classList.remove("show");
  document.body.style.overflow = "";
}

function renderSearchResults(query) {
  const term = query.trim().toLocaleLowerCase("ka");

  if (!term) {
    searchResults.innerHTML =
      '<div class="search-empty">დაიწყე აკრეფა პროდუქტის მოსაძებნად.</div>';
    return;
  }

  const products = [...document.querySelectorAll("[data-product]")];

  const matches = products.filter(product => {
    const text = [
      product.dataset.name || "",
      product.dataset.keywords || "",
      product.innerText || ""
    ].join(" ").toLocaleLowerCase("ka");

    return !term || text.includes(term);
  });

  if (!matches.length) {
    searchResults.innerHTML =
      '<div class="search-empty">შესაბამისი პროდუქტი ვერ მოიძებნა.<br>სცადე სხვა საძიებო სიტყვა.</div>';
    return;
  }

  searchResults.innerHTML = matches.map((product, index) => {
    const name = product.dataset.name || "პროდუქტი";
    const category = product.querySelector(".product-category")?.textContent || "";
    const price = product.querySelector(".product-price")?.textContent || "";
    const image = product.querySelector(".product-photo img")?.getAttribute("src") || "";

    return `
      <button class="search-result" type="button" data-search-index="${index}">
        <span class="search-result-media" aria-hidden="true">
          ${image ? `<img src="${escapeHTML(image)}" alt="${escapeHTML(name)}">` : ""}
        </span>
        <span>
          <strong>${escapeHTML(name)}</strong>
          <small>${escapeHTML(category)}</small>
        </span>
        <em>${escapeHTML(price)}</em>
      </button>
    `;
  }).join("");

  searchResults.querySelectorAll("[data-search-index]").forEach((button, index) => {
    button.onclick = () => {
      matches[index].scrollIntoView({ behavior: "smooth", block: "center" });
      closeSearch();
      searchInput.value = "";
    };
  });
}

$("searchBtn").onclick = openSearch;
$("closeSearch").onclick = closeSearch;
searchBackdrop.onclick = closeSearch;

searchInput.addEventListener("input", event => {
  renderSearchResults(event.target.value);
});

document.addEventListener("keydown", event => {
  if (event.key === "Escape") {
    closeSearch();
    closeCart();
    $("chatWindow").classList.remove("show");
    $("mobileMenu")?.remove();
  }

  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
    event.preventDefault();
    openSearch();
  }
});

/* LIVE CHAT */

$("chatLauncher").onclick = () => {
  const isOpen = $("chatWindow").classList.toggle("show");
  $("chatLauncher").setAttribute("aria-expanded", String(isOpen));
};

$("chatClose").onclick = () => {
  $("chatWindow").classList.remove("show");
  $("chatLauncher").setAttribute("aria-expanded", "false");
};

$("chatForm").onsubmit = event => {
  event.preventDefault();

  const value = $("chatMessage").value.trim();
  if (!value) return;

  toast("ჩატი ჯერ არ არის დაკავშირებული ოპერატორთან");
  $("chatMessage").value = "";
};

/* MOBILE MENU */

$("mobileToggle").onclick = () => {
  const existing = document.getElementById("mobileMenu");

  if (existing) {
    existing.remove();
    $("mobileToggle").setAttribute("aria-expanded", "false");
    return;
  }

  const menu = document.createElement("div");
  menu.id = "mobileMenu";

  menu.style.cssText = `
    position:fixed;
    top:66px;
    left:12px;
    right:12px;
    z-index:39;
    padding:22px;
    background:rgba(255,255,255,.97);
    backdrop-filter:blur(20px);
    -webkit-backdrop-filter:blur(20px);
    border:1px solid #eee;
    border-radius:20px;
    box-shadow:0 15px 40px rgba(0,0,0,.08);
    display:grid;
    gap:20px;
    font-size:12px;
  `;

  menu.innerHTML = `
    <a href="#products">პროდუქცია</a>
    <a href="#about">ჩვენ შესახებ</a>
    <a href="#journal">ბლოგი</a>
    <a href="#delivery">მიწოდება</a>
    <a href="#contact">კონტაქტი</a>
  `;

  document.body.appendChild(menu);
  $("mobileToggle").setAttribute("aria-expanded", "true");

  menu.querySelectorAll("a").forEach(link => {
    link.onclick = () => {
      menu.remove();
      $("mobileToggle").setAttribute("aria-expanded", "false");
    };
  });

  document.addEventListener("click", function closeMobileMenu(event) {
    if (!menu.contains(event.target) && !$("mobileToggle").contains(event.target)) {
      menu.remove();
      $("mobileToggle").setAttribute("aria-expanded", "false");
      document.removeEventListener("click", closeMobileMenu);
    }
  });
};

/* NEWSLETTER */

$("newsletterForm").onsubmit = event => {
  event.preventDefault();
  toast("მადლობა! გამოწერის სერვისი მალე გააქტიურდება.");
  event.target.reset();
};

/* INITIALIZE */

updateAuthUI();

/* SCROLL REVEALS — kept inside a valid script element */

(() => {
  const revealItems = document.querySelectorAll(".scroll-reveal");

  if (!("IntersectionObserver" in window)) {
    revealItems.forEach(element => element.classList.add("is-visible"));
    return;
  }

  const observer = new IntersectionObserver((entries, currentObserver) => {
    entries.forEach(entry => {
      if (entry.isIntersecting) {
        entry.target.classList.add("is-visible");
        currentObserver.unobserve(entry.target);
      }
    });
  }, {
    threshold: 0.12,
    rootMargin: "0px 0px -45px 0px"
  });

  revealItems.forEach(element => observer.observe(element));
})();
