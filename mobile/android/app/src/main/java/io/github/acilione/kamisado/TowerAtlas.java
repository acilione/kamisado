package io.github.acilione.kamisado;

import android.content.res.AssetManager;
import android.graphics.*;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.Scanner;
import org.json.*;

/** Offline Three.js renders. The print is separate so it follows continuous board rotation. */
final class TowerAtlas {
    private final Bitmap bodies, prints;
    private final int size, angles, printSize;
    private final float[] elevations;
    private final Map<String, Integer> colors = new HashMap<>();
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    private final Rect source = new Rect();
    private final RectF destination = new RectF();
    private final Matrix transform = new Matrix();
    private final float[] printCorners;
    final float crownHeight, crownRadius, focusHeight, span;

    TowerAtlas(AssetManager assets) {
        try (InputStream stream = assets.open("towers/layout.json");
             Scanner scanner = new Scanner(stream, StandardCharsets.UTF_8.name())) {
            JSONObject layout = new JSONObject(scanner.useDelimiter("\\A").next());
            size = layout.getInt("size");
            angles = layout.getInt("angles");
            printSize = layout.getInt("printSize");
            span = (float)layout.getDouble("span");
            focusHeight = (float)layout.getDouble("focusHeight");
            crownHeight = (float)layout.getDouble("crownHeight");
            crownRadius = (float)layout.getDouble("crownRadius");
            JSONArray views = layout.getJSONArray("elevations"), palette = layout.getJSONArray("colors");
            elevations = new float[views.length()];
            for (int i = 0; i < elevations.length; i++) elevations[i] = (float)views.getDouble(i);
            for (int i = 0; i < palette.length(); i++) colors.put(palette.getString(i), i);
            bodies = load(assets, "bodies.webp");
            prints = load(assets, "prints.png");
            printCorners = new float[] {0, 0, printSize, 0, printSize, printSize, 0, printSize};
        } catch (IOException | JSONException e) {
            throw new IllegalStateException("Could not load the bundled tower artwork", e);
        }
    }

    private static Bitmap load(AssetManager assets, String name) throws IOException {
        try (InputStream stream = assets.open("towers/" + name)) {
            Bitmap image = BitmapFactory.decodeStream(stream);
            if (image == null) throw new IOException("Invalid tower image: " + name);
            return image;
        }
    }

    void drawBody(Canvas canvas, boolean black, int rank, double pitch, double angle, float roll,
                  float crownX, float crownY, float pixelsPerUnit) {
        int view = 0;
        while (view + 1 < elevations.length && pitch > (elevations[view] + elevations[view + 1]) * .5)
            view++;
        // Eightfold symmetry leaves just one 45-degree sector of body renders.
        int col = Math.floorMod((int)Math.round((angle % 45) * angles / 45), angles);
        int row = ((black ? 0 : 2) + (rank > 0 ? 1 : 0)) * elevations.length + view;
        source.set(col * size, row * size, (col + 1) * size, (row + 1) * size);
        float half = span * pixelsPerUnit / 2;
        float offset = (float)Math.cos(Math.toRadians(elevations[view])) * (crownHeight - focusHeight) * pixelsPerUnit;
        destination.set(-half, offset - half, half, offset + half);
        canvas.save();
        canvas.translate(crownX, crownY);
        canvas.rotate(roll);
        canvas.drawBitmap(bodies, source, destination, paint);
        canvas.restore();
    }

    void drawPrint(Canvas canvas, boolean black, int rank, String color, boolean symbols, float[] corners) {
        int col = colors.get(color);
        int row = ((black ? 0 : 4) + rank) * 2 + (symbols ? 1 : 0);
        source.set(col * printSize, row * printSize, (col + 1) * printSize, (row + 1) * printSize);
        destination.set(0, 0, printSize, printSize);
        if (!transform.setPolyToPoly(printCorners, 0, corners, 0, 4)) return;
        canvas.save();
        canvas.concat(transform);
        canvas.drawBitmap(prints, source, destination, paint);
        canvas.restore();
    }
}
