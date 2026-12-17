#include "../../assets/quad_mesh_data.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    assert(QUAD_PART_COUNT == 7 && QUAD_TRIANGLE_COUNT * 3 == QUAD_INDEX_COUNT);
    assert(QUAD_TRIANGLE_COUNT >= 6000 && QUAD_TRIANGLE_COUNT <= 13000 && QUAD_VERTEX_COUNT < 65536);
    assert(!strcmp(quad_parts[0].name, "Body_Core") && quad_parts[0].parent == -1);
    assert(!strcmp(quad_parts[1].name, "Frame_Arms") && quad_parts[1].parent == 0);
    assert(!strcmp(quad_parts[2].name, "Motors") && quad_parts[2].parent == 1);
    for (int i = 0; i < 4; ++i) {
        const QuadPart *part = &quad_parts[i + 3];
        char name[] = "Prop_0";
        name[5] += i;
        assert(!strcmp(part->name, name) && part->parent == 1);
        assert(fabsf(hypotf(part->pivot[0], part->pivot[2]) - 1.83f) < .0001f);
    }
    int seen[QUAD_INDEX_COUNT] = {0};
    int alpha = 0;
    for (int i = 0; i < QUAD_DRAW_COUNT; ++i) {
        const QuadDraw *d = &quad_draws[i];
        assert(d->part < QUAD_PART_COUNT && d->material < QUAD_MATERIAL_COUNT);
        const QuadMaterial *m = &quad_materials[d->material];
        assert(m->opacity > 0 && m->opacity <= 1);
        if (m->opacity < 1) alpha++;
        else assert(!alpha);
        assert(d->count && d->count % 3 == 0 && d->first + d->count <= QUAD_INDEX_COUNT);
        for (unsigned j = d->first; j < d->first + d->count; ++j) {
            ++seen[j];
            assert(quad_indices[j] < QUAD_VERTEX_COUNT);
            const QuadVertex *v = &quad_vertices[quad_indices[j]];
            const float *n = v->normal;
            assert(fabsf(n[0]*n[0] + n[1]*n[1] + n[2]*n[2] - 1) < .0001f);
            for (int k = 0; k < 3; ++k) assert(isfinite(v->position[k]));
        }
    }
    assert(alpha == 8);
    for (int i = 0; i < QUAD_INDEX_COUNT; ++i) assert(seen[i] == 1);
    printf("PASS shared mesh: %d triangles, %d draws, 4 pivots, normals, alpha order\n",
           QUAD_TRIANGLE_COUNT, QUAD_DRAW_COUNT);
}
