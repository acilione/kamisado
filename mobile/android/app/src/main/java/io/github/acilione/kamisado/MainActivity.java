package io.github.acilione.kamisado;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import android.widget.*;
import java.util.*;
import org.json.*;

public final class MainActivity extends Activity {
    private static final String ENGINE = "https://appassets.androidplatform.net";
    private static final int PAPER = 0xfff0f3e8, MUTED = 0xffb5c6bc;
    private static final String[] MODES = {"Computer", "Host game", "Join game"};
    private final Handler ui = new Handler(Looper.getMainLooper());
    private FrameLayout root;
    private LinearLayout column, controls;
    private TextView message, heading, clock, round, blackSeat, whiteSeat;
    private Button resetView;
    private BoardView board;
    private TowerAtlas towerAtlas;
    private WebView engine;
    private GameTunnel tunnel;
    private JSONObject art, state;
    private JSONArray legal;
    private String side = "", mode = "Computer", origin = "", invite = "", pendingLink, phase = "";
    private boolean ready, building, inactive, expanded;
    private int generation;
    private long receivedAt, roundDeadline;
    private SharedPreferences prefs;
    private final Runnable tick = new Runnable() {
        public void run() {
            showClocks();
            if (!inactive && needsClockUpdates())
                ui.postDelayed(this, 250);
        }
    };
    @Override
    public void onCreate(Bundle saved) {
        super.onCreate(saved);
        prefs = getSharedPreferences("board", MODE_PRIVATE);
        root = new FrameLayout(this);
        setContentView(root);
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            v.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets;
        });
        capture(getIntent());
        reset(null);
    }
    private void capture(Intent intent) {
        Uri uri = intent == null ? null : intent.getData();
        if (uri != null && "kamisado".equals(uri.getScheme()) && "join".equals(uri.getHost())
            && uri.toString().length() <= 16384)
            pendingLink = uri.toString();
    }
    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        capture(intent);
        if (pendingLink != null) {
            String url = pendingLink;
            pendingLink = null;
            leave(() -> {
                pendingLink = url;
                reset(null);
            });
        }
    }
    private JSONObject fields(Object... values) {
        JSONObject obj = new JSONObject();
        try {
            for (int i = 0; i < values.length; i += 2) obj.put((String) values[i], values[i + 1]);
        } catch (JSONException e) {
            throw new IllegalArgumentException(e);
        }
        return obj;
    }
    private void command(JSONObject data) {
        if (engine != null && ready)
            engine.evaluateJavascript("window.gameCommand(" + data.toString() + ")", null);
    }
    private void action(String name) {
        command(fields("action", name));
    }
    private void reset(String note) {
        dispose();
        ready = false;
        building = false;
        state = null;
        board = null;
        clock = null;
        resetView = null;
        phase = "";
        origin = invite = "";
        roundDeadline = 0;
        int session = generation;
        tunnel = new GameTunnel(this, new GameTunnel.Listener() {
            public void event(String name, JSONObject payload) {
                runOnUiThread(() -> {
                    if (session != generation)
                        return;
                    if (name.equals("request"))
                        command(payload);
                    else if (name.equals("stopped"))
                        reset("The tunnel closed. Create a new invitation.");
                    else if (name.equals("status"))
                        notice(payload.optBoolean("reconnecting") ? "Reconnecting to your invitation service…"
                                                                  : "Invitation service connected.");
                });
            }
            public void started(String address) {
                runOnUiThread(() -> {
                    if (session != generation)
                        return;
                    origin = address;
                    createMatch(false);
                });
            }
            public void failed(String reason) {
                runOnUiThread(() -> {
                    if (session != generation)
                        return;
                    building = false;
                    menu(reason);
                });
            }
        });
        engine = new WebView(this);
        engine.getSettings().setJavaScriptEnabled(true);
        engine.getSettings().setDomStorageEnabled(true);
        engine.getSettings().setAllowFileAccess(false);
        engine.getSettings().setAllowContentAccess(false);
        engine.addJavascriptInterface(new Object() {
            @JavascriptInterface
            public void publish(String json) {
                if (json.length() > 262144)
                    return;
                runOnUiThread(() -> {
                    if (session == generation)
                        receive(json);
                });
            }
        }, "AndroidGame");
        engine.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                return true;
            }
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView v, WebResourceRequest r) {
                Uri uri = r.getUrl();
                String file = uri.getPath();
                if (ENGINE.equals(uri.getScheme() + "://" + uri.getAuthority())
                    && ("/index.html".equals(file) || "/engine.js".equals(file))) {
                    try {
                        Map<String, String> headers = new HashMap<>();
                        headers.put("Content-Security-Policy",
                            "default-src 'none'; script-src 'self'; worker-src blob:; connect-src https://*.peerjs.com wss://*.peerjs.com https://peerjs.com wss://peerjs.com; frame-src 'none'; object-src 'none'; base-uri 'none'");
                        return new WebResourceResponse(
                            file.endsWith(".js") ? "application/javascript" : "text/html", "UTF-8", 200, "OK",
                            headers, getAssets().open("engine" + file));
                    } catch (java.io.IOException e) {
                        return denied();
                    }
                }
                // Signalling can fetch its ID over HTTPS. No remote document or script is loaded.
                if (!r.isForMainFrame() && "https".equals(uri.getScheme())
                    && ("peerjs.com".equals(uri.getHost())
                        || (uri.getHost() != null && uri.getHost().endsWith(".peerjs.com"))))
                    return null;
                return denied();
            }
            private WebResourceResponse denied() {
                return new WebResourceResponse(
                    "text/plain", "UTF-8", 403, "Forbidden", Collections.emptyMap(), null);
            }
        });
        root.addView(engine, new FrameLayout.LayoutParams(1, 1));
        engine.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        engine.loadUrl(ENGINE + "/index.html");
        menu(note);
    }
    private void dispose() {
        generation++;
        if (tunnel != null) {
            tunnel.destroy();
            tunnel = null;
        }
        if (engine != null) {
            engine.removeJavascriptInterface("AndroidGame");
            root.removeView(engine);
            engine.destroy();
            engine = null;
        }
    }
    private void receive(String raw) {
        try {
            JSONObject packet = new JSONObject(raw);
            String kind = packet.getString("kind");
            switch (kind) {
                case "ready":
                    ready = true;
                    art = packet.getJSONObject("value");
                    if (inactive)
                        command(fields("action", "suspend", "suspended", true));
                    if (pendingLink != null) {
                        String url = pendingLink;
                        pendingLink = null;
                        mode = MODES[2];
                        menu(null);
                        join(url);
                    } else if (primary != null) {
                        if (level != null && mode.equals(MODES[0])) {
                            int index = level.getSelectedItemPosition();
                            level.setAdapter(new ArrayAdapter<>(
                                this, android.R.layout.simple_spinner_dropdown_item, levelNames()));
                            level.setSelection(index);
                        }
                        primary.setEnabled(true);
                    }
                    break;
                case "board": {
                    JSONObject value = packet.getJSONObject("value");
                    state = value.getJSONObject("state");
                    side = value.optString("color", "");
                    legal = value.getJSONArray("legal");
                    receivedAt = SystemClock.elapsedRealtime();
                    String next = state.optBoolean("finished") ? "finished" : state.optString("roundState");
                    if (!next.equals(phase)) {
                        phase = next;
                        gameScreen();
                    }
                    updateGame();
                    break;
                }
                case "invitation": {
                    JSONObject data = packet.getJSONObject("value");
                    invite = data.getString("link");
                    if ("waiting_start".equals(phase))
                        lobby(data);
                    break;
                }
                case "roundDeadline":
                    roundDeadline = packet.optLong("value");
                    showClocks();
                    break;
                case "guestFrame": {
                    JSONObject data = packet.getJSONObject("value");
                    tunnel.send(data.getString("session"), data.getJSONObject("frame"));
                    break;
                }
                case "browser": {
                    Uri url = Uri.parse(packet.getString("value"));
                    if (("https".equals(url.getScheme()) || "http".equals(url.getScheme()))
                        && url.getHost() != null)
                        startActivity(
                            new Intent(Intent.ACTION_VIEW, url).addCategory(Intent.CATEGORY_BROWSABLE));
                    break;
                }
                case "reply": {
                    String reply = packet.getString("value");
                    new AlertDialog.Builder(this)
                        .setTitle("Send your reply to the host")
                        .setMessage(
                            "Keep Kamisado open after sharing. The host pastes your reply to connect.")
                        .setPositiveButton("Share reply", (d, w) -> share(reply))
                        .setNegativeButton("Cancel", (d, w) -> reset(null))
                        .show();
                    break;
                }
                case "menu":
                    reset(packet.optString("value"));
                    break;
                case "error":
                    building = false;
                    if (primary != null)
                        primary.setEnabled(true);
                case "notice":
                    notice(packet.optString("value"));
                    break;
            }
        } catch (JSONException | ActivityNotFoundException e) {
            notice("Could not open the game or invitation.");
        }
    }
    private Button primary;
    private Spinner level, length, timer, color, positions, provider;
    private int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
    private void page() {
        for (int i = root.getChildCount() - 1; i >= 0; i--)
            if (root.getChildAt(i) != engine)
                root.removeViewAt(i);
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        root.addView(scroll);
        column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setPadding(dp(10), dp(16), dp(10), dp(18));
        scroll.addView(column);
        primary = null;
        message = null;
        clock = null;
        resetView = null;
        board = null;
        controls = null;
    }
    private TextView text(LinearLayout parent, String value, int size, int tint) {
        TextView t = new TextView(this);
        t.setText(value);
        t.setTextSize(size);
        t.setTextColor(tint);
        t.setPadding(dp(6), dp(4), dp(6), dp(4));
        parent.addView(t);
        return t;
    }
    private void title(String value) {
        heading = text(column, value, 26, PAPER);
        heading.setTypeface(Typeface.SERIF, Typeface.BOLD);
    }
    private LinearLayout row() {
        LinearLayout r = new LinearLayout(this);
        r.setGravity(Gravity.CENTER_VERTICAL);
        column.addView(r);
        return r;
    }
    private Button button(LinearLayout parent, String label, Runnable click) {
        Button b = new Button(this);
        b.setAllCaps(false);
        b.setText(label);
        b.setMinHeight(dp(48));
        b.setOnClickListener(v -> click.run());
        if (parent.getOrientation() == LinearLayout.HORIZONTAL)
            parent.addView(b, new LinearLayout.LayoutParams(0, -2, 1));
        else
            parent.addView(b);
        return b;
    }
    private void styleButton(Button b, int fill, int foreground) {
        android.graphics.drawable.GradientDrawable surface = new android.graphics.drawable.GradientDrawable();
        surface.setColor(fill);
        surface.setCornerRadius(dp(12));
        b.setBackground(new android.graphics.drawable.RippleDrawable(
            android.content.res.ColorStateList.valueOf(0x447f9e85), surface, null));
        b.setTextColor(foreground);
        b.setPadding(dp(6), dp(8), dp(6), dp(8));
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) b.getLayoutParams();
        lp.setMargins(dp(2), dp(4), dp(2), dp(4));
        b.setLayoutParams(lp);
    }
    private Spinner choice(String key, String label, String[] items, int fallback) {
        LinearLayout group = row();
        TextView name = text(group, label, 15, MUTED);
        name.setLayoutParams(new LinearLayout.LayoutParams(0, -2, 1));
        Spinner s = new Spinner(this);
        s.setContentDescription(label);
        s.setMinimumHeight(dp(48));
        s.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, items));
        group.addView(s, new LinearLayout.LayoutParams(0, -2, 1.3f));
        s.setSelection(Math.min(items.length - 1, prefs.getInt(key, fallback)));
        s.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            public void onNothingSelected(AdapterView<?> v) {}
            public void onItemSelected(AdapterView<?> v, View x, int index, long id) {
                prefs.edit().putInt(key, index).apply();
            }
        });
        return s;
    }
    private EditText linkField, relayField;
    private String[] levelNames() {
        String[] names = new String[10];
        for (int i = 0; i < names.length; i++)
            names[i] = (i + 1) + (art == null ? "" : " · " + art.optJSONArray("levels").optString(i));
        return names;
    }
    private void share(String value) {
        startActivity(Intent.createChooser(
            new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, value),
            "Invite a friend"));
    }
    private void menu(String note) {
        page();
        title("Kamisado");
        LinearLayout nav = row();
        for (String item : MODES) {
            Button b = button(nav, item, () -> {
                if (!building) {
                    mode = item;
                    menu(null);
                }
            });
            b.setSelected(item.equals(mode));
            styleButton(b, item.equals(mode) ? 0xff395447 : 0xff24342e, PAPER);
        }
        if (mode.equals(MODES[2])) {
            text(column, "Open a friend's invitation", 20, PAPER);
            linkField = new EditText(this);
            linkField.setSingleLine(true);
            linkField.setHint("Invitation link");
            linkField.setInputType(17);
            column.addView(linkField);
            primary = button(column, "Join game", () -> join(linkField.getText().toString().trim()));
            relayField = new EditText(this);
            relayField.setHint("Temporary TURN settings (ICE servers JSON)");
            relayField.setInputType(
                android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
            relayField.setSaveEnabled(false);
            if (Build.VERSION.SDK_INT >= 26)
                relayField.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
            if (Build.VERSION.SDK_INT >= 26)
                relayField.setImeOptions(
                    android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
            button(column, "Relay settings",
                ()
                    -> relayField.setVisibility(
                        relayField.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE));
            relayField.setVisibility(View.GONE);
            column.addView(relayField);
        } else {
            if (mode.equals(MODES[0])) {
                level = choice("level", "Difficulty", levelNames(), 4);
            } else
                provider =
                    choice("provider", "Invitation service", new String[] {"tunnl.gg", "Cloudflare"}, 0);
            LinearLayout menu = column;
            Button settings = button(menu, expanded ? "Hide match settings" : "Match settings", () -> {
                expanded = !expanded;
                menu(null);
            });
            settings.setContentDescription(expanded ? "Collapse match settings" : "Expand match settings");
            LinearLayout options = new LinearLayout(this);
            options.setOrientation(LinearLayout.VERTICAL);
            menu.addView(options);
            options.setVisibility(expanded ? View.VISIBLE : View.GONE);
            column = options;
            length = choice("length", "Match length",
                new String[] {"Single round", "3 points", "7 points", "15 points"}, 1);
            timer = choice("time", "Time per player",
                new String[] {"No limit", "1 minute", "3 minutes", "5 minutes", "10 minutes", "30 minutes"},
                0);
            color = choice("side", "Your side", new String[] {"Random", "Black", "White"}, 0);
            positions =
                choice("position", "Starting positions", new String[] {"Standard", "Fill", "Random"}, 0);
            column = menu;
            primary = button(column, mode.equals(MODES[0]) ? "Start game" : "Create game & invite", () -> {
                if (building)
                    return;
                building = true;
                primary.setEnabled(false);
                if (mode.equals(MODES[0]))
                    createMatch(true);
                else {
                    notice("Connecting to the invitation service…");
                    tunnel.start(provider.getSelectedItemPosition() == 0 ? "tunnl" : "cloudflare");
                }
            });
        }
        styleButton(primary, 0xffbbd8ae, 0xff18231c);
        if (!mode.equals(MODES[2]))
            displayOptions();
        primary.setEnabled(ready && !building);
        message = text(column, note == null ? "" : note, 15, MUTED);
        message.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        button(column, "How to play",
            ()
                -> new AlertDialog.Builder(this)
                       .setTitle("How to play")
                       .setMessage(
                           "Reach your opponent’s home row. Tap a tower, then a marked square straight ahead or diagonally. Its landing color decides which tower your opponent must move. Promoted towers can push weaker towers. The player who loses a round starts the next one.")
                       .setPositiveButton("Got it", null)
                       .show());
    }
    private void join(String value) {
        if (!ready || value.isEmpty()) {
            notice("Paste your friend’s invitation.");
            return;
        }
        command(fields("action", "join", "value", value, "relayJson",
            relayField == null ? "" : relayField.getText().toString()));
    }
    private void createMatch(boolean solo) {
        command(fields("action", "start", "settings",
            fields("matchType", new String[] {"1", "3", "7", "15"}[length.getSelectedItemPosition()], "timer",
                new String[] {"0", "60", "180", "300", "600", "1800"}[timer.getSelectedItemPosition()],
                "colorMode", new String[] {"random", "black", "white"}[color.getSelectedItemPosition()],
                "positionMode",
                new String[] {"standard", "fill", "random"}[positions.getSelectedItemPosition()], "opponent",
                solo ? "computer" : "human", "aiLevel", solo ? level.getSelectedItemPosition() + 1 : 1)));
    }
    private void notice(String value) {
        if (message != null) {
            message.setText(value);
            if (board != null) message.setVisibility(value.isEmpty() ? View.GONE : View.VISIBLE);
        }
    }
    private void displayOptions() {
        LinearLayout r = row();
        Switch symbols = new Switch(this);
        symbols.setText("Symbols  ");
        symbols.setChecked(prefs.getBoolean("symbols", false));
        r.addView(symbols, new LinearLayout.LayoutParams(0, dp(48), 1));
        Switch view = new Switch(this);
        view.setText("3D view  ");
        view.setChecked(prefs.getBoolean("3d", false));
        r.addView(view, new LinearLayout.LayoutParams(0, dp(48), 1));
        Runnable update = () -> {
            prefs.edit()
                .putBoolean("symbols", symbols.isChecked())
                .putBoolean("3d", view.isChecked())
                .apply();
            if (board != null) {
                board.display(symbols.isChecked(), view.isChecked());
                resetView.setVisibility(view.isChecked() ? View.VISIBLE : View.GONE);
            }
        };
        view.setOnCheckedChangeListener((b, on) -> update.run());
        symbols.setOnCheckedChangeListener((b, on) -> update.run());
    }
    private void divider() {
        View line = new View(this);
        line.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        line.setBackgroundColor(0xff49554a);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, dp(1));
        lp.setMargins(dp(4), dp(4), dp(4), dp(4));
        column.addView(line, lp);
    }
    private void gameScreen() {
        page();
        building = false;
        if (phase.equals("waiting_start")) {
            title("Waiting for your friend");
            command(fields("action", "invite", "value", origin));
            return;
        }
        column.setPadding(dp(8), dp(6), dp(8), dp(12));
        LinearLayout mast = row();
        TextView name = text(mast, "Kamisado", 20, PAPER);
        name.setTypeface(Typeface.SERIF);
        name.setLayoutParams(new LinearLayout.LayoutParams(0, -2, 1));
        text(mast, side.isEmpty() ? "Spectating" : state.optJSONObject("computer") != null
            ? "Computer match" : "Friend match", 14, MUTED);
        divider();
        heading = text(column, "", 21, PAPER);
        heading.setTypeface(Typeface.SERIF);
        heading.setIncludeFontPadding(false);
        heading.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        LinearLayout scores = row();
        round = text(scores, "", 14, 0xffdebf83);
        blackSeat = text(scores, "", 14, PAPER);
        whiteSeat = text(scores, "", 14, PAPER);
        clock = text(column, "", 14, MUTED);
        clock.setTypeface(Typeface.MONOSPACE);
        if (towerAtlas == null) towerAtlas = new TowerAtlas(getAssets());
        board = new BoardView(this, art, towerAtlas, new BoardView.Actions() {
            public void move(int r, int c, int toR, int toC) {
                command(
                    fields("action", "move", "move", fields("fromR", r, "fromC", c, "toR", toR, "toC", toC)));
            }
            public void hint(String value) {
                notice(value);
            }
        });
        LinearLayout.LayoutParams boardLayout = new LinearLayout.LayoutParams(-1, -2);
        boardLayout.gravity = Gravity.CENTER_HORIZONTAL;
        column.addView(board, boardLayout);
        board.display(prefs.getBoolean("symbols", false), prefs.getBoolean("3d", false));
        message = text(column, "", 15, PAPER);
        message.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        controls = row();
        divider();
        displayOptions();
        LinearLayout footer = row();
        resetView = button(footer, "Reset view", () -> board.resetCamera());
        resetView.setVisibility(prefs.getBoolean("3d", false) ? View.VISIBLE : View.GONE);
        styleButton(resetView, 0xff26372e, PAPER);
        Button exit = button(footer, phase.equals("finished") ? "Back to menu" : "End game",
            () -> leave(() -> reset(null)));
        styleButton(exit, 0xff20302a, MUTED);
    }
    private void lobby(JSONObject data) {
        page();
        title("Waiting for your friend");
        text(column, "Share this link or scan the code to join.", 16, MUTED);
        TextView url = text(column, invite, 16, PAPER);
        url.setTextIsSelectable(true);
        int n = data.optInt("size");
        JSONArray dots = data.optJSONArray("dots");
        if (n > 0 && n < 180 && dots != null) {
            Bitmap bmp = Bitmap.createBitmap(n + 8, n + 8, Bitmap.Config.ARGB_8888);
            bmp.eraseColor(Color.WHITE);
            for (int y = 0; y < n; y++)
                for (int x = 0; x < n; x++)
                    if (dots.optInt(y * n + x) != 0)
                        bmp.setPixel(x + 4, y + 4, Color.BLACK);
            ImageView image = new ImageView(this);
            android.graphics.drawable.BitmapDrawable qr =
                new android.graphics.drawable.BitmapDrawable(getResources(), bmp);
            qr.setFilterBitmap(false);
            image.setImageDrawable(qr);
            column.addView(image, new LinearLayout.LayoutParams(-1, dp(180)));
        }
        button(column, "Share link", () -> share(invite));
        button(column, "Cancel lobby", () -> reset("Lobby closed."));
        message = text(column, "", 15, MUTED);
    }
    private void updateGame() {
        if (board == null)
            return;
        String turn = state.optString("turn"), required = state.optString("requiredColor", "null");
        boolean mine = turn.equals(side);
        String prompt = mine ? "Your turn" : ("black".equals(turn) ? "Black to move" : "White to move");
        if (phase.equals("finished"))
            prompt = state.optString("winner") + " · Match over";
        else if (phase.equals("waiting_confirmation"))
            prompt = state.optString("roundWinner") + " won this round";
        else if (phase.equals("waiting_fill_choice"))
            prompt = "Choose the next starting positions";
        if (phase.equals("playing")) {
            String cue = required.equals("null") ? "Free choice of tower" : "Move the " + required + " tower";
            android.text.SpannableString line = new android.text.SpannableString(prompt + "\n" + cue);
            int start = prompt.length() + 1, end = line.length();
            line.setSpan(new android.text.style.RelativeSizeSpan(.72f), start, end, 0);
            line.setSpan(new android.text.style.TypefaceSpan("sans-serif"), start, end, 0);
            line.setSpan(new android.text.style.ForegroundColorSpan(MUTED), start, end, 0);
            heading.setText(line);
        } else {
            heading.setText(prompt);
        }
        board.position(state, side, legal);
        controls.removeAllViews();
        if (!side.isEmpty() && phase.equals("waiting_confirmation")
            && !state.optJSONArray("confirmations").toString().contains(side))
            button(controls, "Ready for next round", () -> action("confirm"));
        if (phase.equals("waiting_fill_choice") && side.equals(state.optString("defender")))
            for (String direction : new String[] {"left", "right"})
                button(controls, "Fill from " + direction,
                    () -> command(fields("action", "fill", "value", direction)));
        JSONObject scores = state.optJSONObject("scores");
        round.setText("Round " + state.optInt("round"));
        blackSeat.setText("Black " + scores.optInt("black") + ("black".equals(side) ? " · You" : ""));
        whiteSeat.setText("White " + scores.optInt("white") + ("white".equals(side) ? " · You" : ""));
        blackSeat.setTypeface(Typeface.DEFAULT, "black".equals(turn) ? Typeface.BOLD : Typeface.NORMAL);
        whiteSeat.setTypeface(Typeface.DEFAULT, "white".equals(turn) ? Typeface.BOLD : Typeface.NORMAL);
        notice("");
        startClockUpdates();
    }
    private boolean needsClockUpdates() {
        return clock != null && state != null
            && (phase.equals("waiting_confirmation")
                || (phase.equals("playing") && state.optJSONObject("timer").optBoolean("enabled")));
    }
    private void startClockUpdates() {
        ui.removeCallbacks(tick);
        if (!inactive && needsClockUpdates())
            ui.post(tick);
        else
            showClocks();
    }
    private void showClocks() {
        if (clock == null || state == null)
            return;
        JSONObject t = state.optJSONObject("timer");
        String label = "";
        if (t.optBoolean("enabled")) {
            for (String who : new String[] {"black", "white"}) {
                long ms = t.optJSONObject("remaining").optLong(who);
                if (phase.equals("playing") && !t.isNull("lastTimestamp")
                    && who.equals(state.optString("turn")))
                    ms -= SystemClock.elapsedRealtime() - receivedAt;
                long sec = Math.max(0, (ms + 999) / 1000);
                label += String.format(Locale.ROOT, "%s %d:%02d   ", who.equals("black") ? "Black" : "White", sec / 60, sec % 60);
            }
        }
        if (phase.equals("waiting_confirmation") && roundDeadline > 0)
            label += "Next round · " + Math.max(0, (roundDeadline - System.currentTimeMillis()) / 1000) + "s";
        clock.setVisibility(label.isEmpty() ? View.GONE : View.VISIBLE);
        if (!android.text.TextUtils.equals(clock.getText(), label))
            clock.setText(label);
    }
    private void leave(Runnable done) {
        if (state == null || state.optBoolean("finished")) {
            done.run();
            return;
        }
        new AlertDialog.Builder(this)
            .setMessage("Leave this match?")
            .setNegativeButton("Keep playing", null)
            .setPositiveButton("Leave", (d, w) -> done.run())
            .show();
    }
    @Override
    public void onBackPressed() {
        if (state != null || building) {
            leave(() -> reset(null));
        } else
            super.onBackPressed();
    }
    @Override
    protected void onResume() {
        super.onResume();
        inactive = false;
        command(fields("action", "suspend", "suspended", false));
        startClockUpdates();
    }
    @Override
    protected void onPause() {
        inactive = true;
        ui.removeCallbacks(tick);
        command(fields("action", "suspend", "suspended", true));
        super.onPause();
    }
    @Override
    public void onDestroy() {
        ui.removeCallbacks(tick);
        dispose();
        super.onDestroy();
    }
}
