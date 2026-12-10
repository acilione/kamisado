package io.github.acilione.kamisado;

import android.content.Context;
import android.graphics.*;
import android.os.Bundle;
import android.view.*;
import androidx.core.graphics.PathParser;
import androidx.core.view.ViewCompat;
import androidx.core.view.accessibility.AccessibilityNodeInfoCompat;
import androidx.customview.widget.ExploreByTouchHelper;
import java.util.HashMap;
import java.util.Map;
import org.json.*;

/** Both projections use the same squares for painting, hit testing and accessibility. */
final class BoardView extends View {
    interface Actions {
        void move(int r, int c, int toR, int toC);
        void hint(String text);
    }
    private final Actions actions;
    private final TowerAtlas towers;
    private final float[] foot = new float[2], crown = new float[2], printQuad = new float[8];
    // Direction and distance of the camera used for all native projections.
    private static final float SINE = .89f, COSINE = .44f, DISTANCE = 12f;
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path shape = new Path();
    private final Cells cells;
    private final ScaleGestureDetector pinch;
    private final JSONArray colors;
    private final Map<String, Integer> inks = new HashMap<>();
    private final Map<String, Path> glyphs = new HashMap<>();
    private JSONObject game;
    private JSONArray legal = new JSONArray();
    private String side;
    private boolean symbols, perspective, dragging;
    private int selected = -1;
    private float rotation, zoom = 1, downX, downY, previousX;
    private final float[][] corners = new float[64][8];
    private final float[] frame = new float[8], coordinate = new float[2];
    BoardView(Context context, JSONObject art, TowerAtlas towers, Actions actions) {
        super(context);
        this.actions = actions;
        this.towers = towers;
        colors = art.optJSONArray("squares");
        JSONObject palette = art.optJSONObject("palette"), paths = art.optJSONObject("symbols");
        palette.keys().forEachRemaining(color -> {
            inks.put(color, Color.parseColor(palette.optString(color)));
            glyphs.put(color, PathParser.createPathFromPathData(paths.optString(color)));
        });
        cells = new Cells();
        ViewCompat.setAccessibilityDelegate(this, cells);
        setFocusable(true);
        pinch = new ScaleGestureDetector(context, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector d) {
                dragging = true;
                zoom = Math.max(.75f, Math.min(1.7f, zoom * d.getScaleFactor()));
                invalidate();
                return true;
            }
        });
    }
    void position(JSONObject state, String player, JSONArray moves) {
        game = state;
        side = player;
        legal = moves;
        selected = -1;
        invalidate();
        cells.invalidateRoot();
    }
    void display(boolean useSymbols, boolean use3D) {
        symbols = useSymbols;
        perspective = use3D;
        invalidate();
    }
    void resetCamera() {
        rotation = 0;
        zoom = 1;
        invalidate();
    }
    @Override
    protected void onMeasure(int width, int height) {
        int w = MeasureSpec.getSize(width);
        int viewport = getRootView().getHeight();
        if (viewport > 0) {
            viewport -= getRootView().getPaddingTop() + getRootView().getPaddingBottom();
            w = Math.min(w, Math.max((int)(160 * getResources().getDisplayMetrics().density), (int)(viewport * .8f)));
        }
        setMeasuredDimension(w, w);
    }
    private JSONObject piece(int id) {
        return game.optJSONArray("board").optJSONArray(id / 8).optJSONObject(id % 8);
    }
    private String tile(int id) {
        return colors.optJSONArray(id / 8).optString(id % 8);
    }
    private int ink(String color) {
        return inks.get(color);
    }
    private boolean target(int id) {
        for (int i = 0; i < legal.length(); i++) {
            JSONObject m = legal.optJSONObject(i);
            if (m.optInt("fromR") * 8 + m.optInt("fromC") == selected
                && m.optInt("toR") * 8 + m.optInt("toC") == id)
                return true;
        }
        return false;
    }
    private boolean movable(int id) {
        for (int i = 0; i < legal.length(); i++) {
            JSONObject m = legal.optJSONObject(i);
            if (m.optInt("fromR") * 8 + m.optInt("fromC") == id)
                return true;
        }
        return false;
    }
    // Project the physical board with a perspective camera. Positive y is above the board.
    private void project(float x, float z, float y, float[] out, int n) {
        float a = boardAngle();
        float u = (float) (x * Math.cos(a) - z * Math.sin(a)),
              v = (float) (x * Math.sin(a) + z * Math.cos(a));
        float scale = viewScale();
        float depth = perspective ? DISTANCE / (DISTANCE - v * COSINE - y * SINE) : 1;
        out[n] = getWidth() / 2f + u * scale * depth;
        out[n + 1] = getHeight() * .50f + (perspective ? v * SINE - y * COSINE : v) * scale * depth;
    }
    private void poly(Canvas canvas, float[] points, int color) {
        shape.reset();
        shape.moveTo(points[0], points[1]);
        for (int i = 2; i < points.length; i += 2) shape.lineTo(points[i], points[i + 1]);
        shape.close();
        p.setColor(color);
        canvas.drawPath(shape, p);
    }
    private float boardAngle() {
        return (perspective ? rotation : 0) + ("white".equals(side) ? 0 : (float)Math.PI);
    }
    private float viewScale() {
        return getWidth() * (perspective ? .096f * zoom : .1175f);
    }
    private void frameFace(Canvas canvas, float radius, float height, int tint) {
        project(-radius, -radius, height, frame, 0);
        project(radius, -radius, height, frame, 2);
        project(radius, radius, height, frame, 4);
        project(-radius, radius, height, frame, 6);
        poly(canvas, frame, tint);
    }
    private void coordinates(Canvas canvas) {
        boolean white = "white".equals(side);
        p.setColor(0xffeddbb6);
        p.setTextAlign(Paint.Align.CENTER);
        p.setTextSize(getWidth() * .022f);
        float baseline = -(p.ascent() + p.descent()) / 2;
        for (int i = 0; i < 8; i++) {
            project(i - 3.5f, white ? 4.12f : -4.12f, 0, coordinate, 0);
            canvas.drawText(String.valueOf((char)('A' + i)), coordinate[0], coordinate[1] + baseline, p);
            project(white ? -4.12f : 4.12f, i - 3.5f, 0, coordinate, 0);
            canvas.drawText(String.valueOf(i + 1), coordinate[0], coordinate[1] + baseline, p);
        }
    }
    private void marking(Canvas canvas, Path glyph, float[] q, int corner, float size, float angle) {
        float x = q[corner] * .82f + q[(corner + 4) % 8] * .18f;
        float y = q[corner + 1] * .82f + q[(corner + 5) % 8] * .18f;
        canvas.save();
        canvas.translate(x, y);
        canvas.rotate(angle);
        canvas.scale(size / 24f, size / 24f);
        canvas.translate(-12, -12);
        p.setStrokeWidth(1.7f);
        p.setStrokeJoin(Paint.Join.ROUND);
        p.setStyle(Paint.Style.STROKE);
        p.setColor(0xff42382e);
        canvas.drawPath(glyph, p);
        p.setStyle(Paint.Style.FILL);
        p.setColor(0xfffff0cc);
        canvas.drawPath(glyph, p);
        canvas.restore();
    }
    @Override
    protected void onDraw(Canvas c) {
        if (game == null)
            return;
        c.drawColor(0xff14201e);
        frameFace(c, 4.24f, -.10f, 0xff241e18);
        frameFace(c, 4.24f, 0, 0xff917a54);
        frameFace(c, 4.21f, 0, 0xff493a2b);
        if (!perspective) coordinates(c);
        java.util.ArrayList<Integer> towers = new java.util.ArrayList<>(16);
        for (int id = 0; id < 64; id++) {
            int r = id / 8, col = id % 8;
            float x = col - 4, z = r - 4;
            float[] q = corners[id];
            project(x, z, 0, q, 0);
            project(x + 1, z, 0, q, 2);
            project(x + 1, z + 1, 0, q, 4);
            project(x, z + 1, 0, q, 6);
            poly(c, q, ink(tile(id)));
            float cx = (q[0] + q[4]) / 2, cy = (q[1] + q[5]) / 2;
            if (symbols) {
                float dx = q[2] - q[0], dy = q[3] - q[1];
                float size = (float)Math.hypot(dx, dy) * .29f;
                float angle = (float)Math.toDegrees(Math.atan2(dy, dx));
                Path glyph = glyphs.get(tile(id));
                marking(c, glyph, q, 0, size, angle);
                marking(c, glyph, q, 4, size, angle + 180);
            }
            if (target(id)) {
                p.setColor(0xfffcf6d8);
                c.drawCircle(cx, cy, getWidth() * .014f, p);
                p.setStyle(Paint.Style.STROKE);
                p.setStrokeWidth(Math.max(1f, getWidth() * .0025f));
                p.setColor(0xff222222);
                c.drawCircle(cx, cy, getWidth() * .014f, p);
                p.setStyle(Paint.Style.FILL);
            }
            if (piece(id) != null)
                towers.add(id);
        }
        towers.sort((a, b) -> Float.compare(corners[a][1] + corners[a][5], corners[b][1] + corners[b][5]));
        for (int id : towers) drawTower(c, id);
    }
    private void drawTower(Canvas c, int id) {
        JSONObject tower = piece(id);
        boolean black = "black".equals(tower.optString("player"));
        float x = id % 8 - 3.5f, z = id / 8 - 3.5f;
        int rank = Math.max(0, Math.min(3, tower.optInt("sumo")));
        project(x, z, 0, foot, 0);
        project(x, z, towers.crownHeight, crown, 0);
        double angle = boardAngle();
        double pitch = 90, yaw = Math.toDegrees(angle);
        float roll = 0, scale = viewScale();
        if (perspective) {
            double u = x * Math.cos(angle) - z * Math.sin(angle);
            double v = x * Math.sin(angle) + z * Math.cos(angle);
            double forward = DISTANCE * COSINE - v;
            pitch = Math.toDegrees(Math.atan2(DISTANCE * SINE - towers.focusHeight, Math.hypot(u, forward)));
            yaw += Math.toDegrees(Math.atan2(-u, forward));
            roll = (float)Math.toDegrees(Math.atan2(crown[0] - foot[0], foot[1] - crown[1]));
            scale *= DISTANCE / (DISTANCE - v * COSINE - towers.focusHeight * SINE);
        }
        if (id == selected || movable(id)) {
            float radius = scale * .40f;
            float h = (float)Math.sin(Math.toRadians(pitch)) * radius;
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(id == selected ? 4 : 2);
            p.setColor(id == selected ? Color.WHITE : 0xffe6d9a8);
            c.drawOval(foot[0] - radius, foot[1] - h, foot[0] + radius, foot[1] + h, p);
            p.setStyle(Paint.Style.FILL);
        }
        towers.drawBody(c, black, rank, pitch, yaw, roll, crown[0], crown[1], scale);
        // The printed disc faces its owner, just like the mesh. Project its four corners
        // continuously so markings stay attached while the camera turns between renders.
        float r = black ? -towers.crownRadius : towers.crownRadius;
        project(x - r, z - r, towers.crownHeight, printQuad, 0);
        project(x + r, z - r, towers.crownHeight, printQuad, 2);
        project(x + r, z + r, towers.crownHeight, printQuad, 4);
        project(x - r, z + r, towers.crownHeight, printQuad, 6);
        towers.drawPrint(c, black, rank, tower.optString("color"), symbols, printQuad);
    }

    private int hit(float x, float y) {
        for (int id = 0; id < 64; id++) {
            float[] q = corners[id];
            boolean pos = false, neg = false;
            for (int i = 0; i < 8; i += 2) {
                int j = (i + 2) % 8;
                float d = (q[j] - q[i]) * (y - q[i + 1]) - (q[j + 1] - q[i + 1]) * (x - q[i]);
                pos |= d > 0;
                neg |= d < 0;
            }
            if ((pos || neg) && !(pos && neg))
                return id;
        }
        return -1;
    }
    private void tap(int id) {
        if (id < 0 || game == null)
            return;
        if (target(id)) {
            int from = selected;
            selected = -1;
            actions.move(from / 8, from % 8, id / 8, id % 8);
        } else if (movable(id)) {
            selected = id == selected ? -1 : id;
            actions.hint(selected < 0 ? "Selection cleared" : "Choose a marked destination.");
        } else {
            selected = -1;
            String required = game.optString("requiredColor", "null");
            actions.hint(!side.equals(game.optString("turn")) ? "Wait for your turn."
                    : required.equals("null")                 ? "Choose one of your marked towers."
                                                              : "Move the " + required + " tower.");
        }
        invalidate();
        cells.invalidateRoot();
    }
    @Override
    public boolean onTouchEvent(MotionEvent e) {
        if (perspective)
            pinch.onTouchEvent(e);
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                downX = previousX = e.getX();
                downY = e.getY();
                dragging = false;
                getParent().requestDisallowInterceptTouchEvent(perspective);
                break;
            case MotionEvent.ACTION_MOVE:
                if (Math.hypot(e.getX() - downX, e.getY() - downY)
                    > ViewConfiguration.get(getContext()).getScaledTouchSlop())
                    dragging = true;
                if (perspective && dragging && e.getPointerCount() == 1) {
                    rotation += (e.getX() - previousX) * .009f;
                    invalidate();
                }
                previousX = e.getX();
                break;
            case MotionEvent.ACTION_UP:
                if (!dragging) {
                    performClick();
                    tap(hit(e.getX(), e.getY()));
                }
                getParent().requestDisallowInterceptTouchEvent(false);
                break;
            case MotionEvent.ACTION_CANCEL:
                getParent().requestDisallowInterceptTouchEvent(false);
                break;
        }
        return true;
    }
    @Override
    public boolean performClick() {
        super.performClick();
        return true;
    }
    @Override
    public boolean dispatchHoverEvent(MotionEvent event) {
        return cells.dispatchHoverEvent(event) || super.dispatchHoverEvent(event);
    }
    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        return cells.dispatchKeyEvent(event) || super.dispatchKeyEvent(event);
    }
    private final class Cells extends ExploreByTouchHelper {
        Cells() {
            super(BoardView.this);
        }
        protected int getVirtualViewAt(float x, float y) {
            int id = hit(x, y);
            return id < 0 ? INVALID_ID : id;
        }
        protected void getVisibleVirtualViews(java.util.List<Integer> out) {
            if (game != null)
                for (int i = 0; i < 64; i++) out.add(i);
        }
        protected void onPopulateNodeForVirtualView(int id, AccessibilityNodeInfoCompat node) {
            float[] q = corners[id];
            float l = q[0], r = l, t = q[1], b = t;
            for (int i = 2; i < 8; i += 2) {
                l = Math.min(l, q[i]);
                r = Math.max(r, q[i]);
                t = Math.min(t, q[i + 1]);
                b = Math.max(b, q[i + 1]);
            }
            node.setBoundsInParent(new Rect((int) l, (int) t, (int) Math.ceil(r), (int) Math.ceil(b)));
            JSONObject tower = piece(id);
            node.setContentDescription((char) ('A' + id % 8) + String.valueOf(id / 8 + 1) + ", " + tile(id)
                + (tower == null
                        ? ""
                        : ", " + tower.optString("player") + " " + tower.optString("color") + " tower")
                + (target(id) ? ", legal destination" : ""));
            node.setSelected(id == selected);
            node.setClickable(true);
            node.addAction(AccessibilityNodeInfoCompat.ACTION_CLICK);
        }
        protected boolean onPerformActionForVirtualView(int id, int action, Bundle args) {
            if (action != AccessibilityNodeInfoCompat.ACTION_CLICK)
                return false;
            tap(id);
            return true;
        }
    }
}
