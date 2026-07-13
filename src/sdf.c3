module font;
import font::ttf;
import std::collections::list;
import std::math;

// Single-channel signed distance field of one glyph.
// Pixel semantics: 0.5 is the outline edge, values above are inside; the
// value maps distance linearly over [-spread, +spread] pixels. Row 0 is
// the top of the bitmap.
struct SdfBitmap {
	char[] pixels; // width * height bytes
	uint width;
	uint height;
	int bearing_x; // left bitmap edge relative to the pen position, px
	int bearing_y; // top bitmap edge above the baseline, px
	float advance; // horizontal advance at the baked size, px
	float spread;  // distance range in px, as passed to bake
	Allocator allocator;
}

// One flattened outline segment in bake-scaled pixel coordinates (y-up).
struct Segment @local {
	float x0;
	float y0;
	float x1;
	float y1;
}

struct Crossing @local {
	float x;
	int dir;
}

// Curve flattening tolerance in pixels.
const float FLATTEN_TOLERANCE = 0.1f;
const int MAX_QUAD_SEGMENTS = 32;

fn void SdfBitmap.free(&self) {
	if (self.pixels.len > 0 && self.allocator) {
		alloc::free(self.allocator, self.pixels);
		self.pixels = {};
	}
}

fn bool SdfBitmap.is_empty(&self) {
	return self.pixels.len == 0;
}

<* Bakes the SDF of `glyph` at em size `px`. `spread` is the half-range of
   the distance field in pixels: the field saturates `spread` px outside
   and inside the edge, so it bounds how far effects (outline, glow) and
   clean magnification can reach. Glyphs without an outline (e.g. space)
   return an empty bitmap with only `advance` set.
   Free the result with SdfBitmap.free. *>
fn SdfBitmap? Font.bake_sdf(&self, uint glyph, float px, float spread = 8.0f, Allocator allocator = mem) {
	float scale = self.scale_for_px(px);
	float advance_px = (float)self.sfnt.advance(glyph) * scale;
	ttf::Outline outline = self.sfnt.outline(glyph, allocator)!;
	defer outline.free();
	return bake_outline(&outline, scale, advance_px, spread, allocator);
}

// Exposed separately so synthetic outlines can be baked in tests.
fn SdfBitmap? bake_outline(ttf::Outline* outline, float scale, float advance_px, float spread, Allocator allocator) {
	if (spread <= 0) spread = 1;
	List{Segment} segments;
	segments.init(allocator);
	defer segments.free();
	flatten_outline(outline, scale, &segments);
	if (segments.len() == 0) {
		return { .advance = advance_px, .spread = spread, .allocator = allocator };
	}

	float xmin = segments[0].x0;
	float ymin = segments[0].y0;
	float xmax = xmin;
	float ymax = ymin;
	foreach (s : segments) {
		xmin = math::min(xmin, math::min(s.x0, s.x1));
		ymin = math::min(ymin, math::min(s.y0, s.y1));
		xmax = math::max(xmax, math::max(s.x0, s.x1));
		ymax = math::max(ymax, math::max(s.y0, s.y1));
	}
	int pad = (int)spread + 2;
	int left = (int)math::floor(xmin) - pad;
	int right = (int)math::ceil(xmax) + pad;
	int bottom = (int)math::floor(ymin) - pad;
	int top = (int)math::ceil(ymax) + pad;
	uint width = (uint)(right - left);
	uint height = (uint)(top - bottom);

	char[] pixels = alloc::new_array(allocator, char, (sz)width * height);
	List{Crossing} crossings;
	crossings.init(allocator);
	defer crossings.free();

	for (uint iy = 0; iy < height; iy++) {
		float y = (float)top - ((float)iy + 0.5f);

		// Signs for this row: nonzero winding from segment crossings.
		// Half-open span rule so shared contour vertices count once.
		crossings.clear();
		foreach (s : segments) {
			if ((s.y0 <= y && y < s.y1) || (s.y1 <= y && y < s.y0)) {
				float t = (y - s.y0) / (s.y1 - s.y0);
				crossings.push({ .x = s.x0 + t * (s.x1 - s.x0), .dir = s.y1 > s.y0 ? 1 : -1 });
			}
		}

		for (uint ix = 0; ix < width; ix++) {
			float x = (float)left + (float)ix + 0.5f;
			int winding = 0;
			foreach (c : crossings) {
				if (c.x > x) winding += c.dir;
			}
			float best = float::max;
			foreach (s : segments) {
				float d = point_segment_dist_sq(x, y, s);
				if (d < best) best = d;
			}
			float signed_dist = winding != 0 ? math::sqrt(best) : -math::sqrt(best);
			float value = 0.5f + signed_dist / (2 * spread);
			if (value < 0) value = 0;
			if (value > 1) value = 1;
			pixels[(sz)iy * width + ix] = (char)(int)(value * 255.0f + 0.5f);
		}
	}

	return {
		.pixels = pixels,
		.width = width,
		.height = height,
		.bearing_x = left,
		.bearing_y = top,
		.advance = advance_px,
		.spread = spread,
		.allocator = allocator,
	};
}

fn float point_segment_dist_sq(float px, float py, Segment s) @inline @local {
	float vx = s.x1 - s.x0;
	float vy = s.y1 - s.y0;
	float wx = px - s.x0;
	float wy = py - s.y0;
	float len_sq = vx * vx + vy * vy;
	float t = len_sq > 0 ? (wx * vx + wy * vy) / len_sq : 0;
	if (t < 0) t = 0;
	if (t > 1) t = 1;
	float dx = wx - t * vx;
	float dy = wy - t * vy;
	return dx * dx + dy * dy;
}

fn void flatten_outline(ttf::Outline* outline, float scale, List{Segment}* out) @local {
	uint start = 0;
	foreach (end : outline.contour_ends) {
		if (end > start) {
			flatten_contour(outline.points[start : end - start], scale, out);
		}
		start = end;
	}
}

// Walks one TrueType contour emitting line segments; consecutive off-curve
// points imply an on-curve point at their midpoint.
fn void flatten_contour(ttf::GlyphPoint[] pts, float scale, List{Segment}* out) @local {
	sz n = pts.len;
	if (n < 2) return;

	// Starting on-curve point: the first point, else the last, else the
	// midpoint of the two (both off-curve).
	float start_x;
	float start_y;
	sz first = 0;
	if (pts[0].on_curve) {
		start_x = pts[0].x * scale;
		start_y = pts[0].y * scale;
		first = 1;
	} else if (pts[n - 1].on_curve) {
		start_x = pts[n - 1].x * scale;
		start_y = pts[n - 1].y * scale;
	} else {
		start_x = (pts[0].x + pts[n - 1].x) * 0.5f * scale;
		start_y = (pts[0].y + pts[n - 1].y) * 0.5f * scale;
	}

	float cur_x = start_x;
	float cur_y = start_y;
	float ctrl_x = 0;
	float ctrl_y = 0;
	bool have_ctrl = false;

	for (sz i = first; i < n; i++) {
		float x = pts[i].x * scale;
		float y = pts[i].y * scale;
		if (pts[i].on_curve) {
			if (have_ctrl) {
				emit_quad(cur_x, cur_y, ctrl_x, ctrl_y, x, y, out);
				have_ctrl = false;
			} else {
				emit_line(cur_x, cur_y, x, y, out);
			}
			cur_x = x;
			cur_y = y;
		} else {
			if (have_ctrl) {
				float mid_x = (ctrl_x + x) * 0.5f;
				float mid_y = (ctrl_y + y) * 0.5f;
				emit_quad(cur_x, cur_y, ctrl_x, ctrl_y, mid_x, mid_y, out);
				cur_x = mid_x;
				cur_y = mid_y;
			}
			ctrl_x = x;
			ctrl_y = y;
			have_ctrl = true;
		}
	}
	// Close the contour
	if (have_ctrl) {
		emit_quad(cur_x, cur_y, ctrl_x, ctrl_y, start_x, start_y, out);
	} else {
		emit_line(cur_x, cur_y, start_x, start_y, out);
	}
}

fn void emit_line(float x0, float y0, float x1, float y1, List{Segment}* out) @local {
	if (x0 == x1 && y0 == y1) return;
	out.push({ .x0 = x0, .y0 = y0, .x1 = x1, .y1 = y1 });
}

fn void emit_quad(float x0, float y0, float cx, float cy, float x1, float y1, List{Segment}* out) @local {
	// Max deviation of a quadratic from its chord is half the distance
	// from the control point to the chord midpoint.
	float dx = cx - (x0 + x1) * 0.5f;
	float dy = cy - (y0 + y1) * 0.5f;
	float deviation = 0.5f * math::sqrt(dx * dx + dy * dy);
	int n = 1;
	if (deviation > FLATTEN_TOLERANCE) {
		n = (int)math::ceil(math::sqrt(deviation / FLATTEN_TOLERANCE));
		if (n > MAX_QUAD_SEGMENTS) n = MAX_QUAD_SEGMENTS;
	}
	float prev_x = x0;
	float prev_y = y0;
	for (int i = 1; i <= n; i++) {
		float t = (float)i / (float)n;
		float u = 1 - t;
		float bx = u * u * x0 + 2 * u * t * cx + t * t * x1;
		float by = u * u * y0 + 2 * u * t * cy + t * t * y1;
		emit_line(prev_x, prev_y, bx, by, out);
		prev_x = bx;
		prev_y = by;
	}
}
