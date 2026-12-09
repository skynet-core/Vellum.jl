package org.vellum.spike;
import android.app.Activity;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
public final class ReadingLight extends Activity {
    static { System.loadLibrary("vellum_model"); }
    private static native int adjust(int level,int direction);
    private static native int argb(int level);
    private int level;
    private TextView display;
    private View swatch;
    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        level = saved == null ? 0 : saved.getInt("level");
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        display = new TextView(this);
        display.setTextSize(28);
        panel.addView(display);
        swatch = new View(this);
        int swatchHeight = Math.round(48 * getResources().getDisplayMetrics().density);
        panel.addView(swatch, LinearLayout.LayoutParams.MATCH_PARENT, swatchHeight);
        panel.addView(button("Less", -1));
        panel.addView(button("More", 1));
        setContentView(panel);
        showReading();
    }
    private Button button(String label, final int direction) {
        Button b = new Button(this);
        b.setText(label);
        b.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) { level = adjust(level,direction); showReading(); }
        });
        return b;
    }
    private void showReading() {
        display.setText("Reading light " + level + "%");
        swatch.setBackgroundColor(argb(level));
    }
    @Override protected void onSaveInstanceState(Bundle out) { super.onSaveInstanceState(out); out.putInt("level",level); }
}
