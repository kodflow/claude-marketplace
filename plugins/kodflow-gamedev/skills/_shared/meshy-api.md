# Meshy API — what the plugin relies on

The one text of the Meshy API facts that `/meshy`, `asset-specialist-meshy`
and `meshy.py` use. Read on **2026-12-21** from Meshy's own documentation of
**API v2**; each section names its page. Licences are not here: they are in
`licence-policy.md` (section *Meshy outputs*). A fact the documentation did not
state is listed under [Unverified](#unverified), never assumed. No request was
sent to the service to check any of it.

| Source | Fetched | sha256 of the body read |
|--------|---------|-------------------------|
| https://docs.meshy.ai/llms-full.txt (every page, concatenated) | 2026-12-21 | `12b64b8382f9a270f65e4a611e93fcff8364a04aaadd9053ebf126f56c41daee` |
| https://docs.meshy.ai/llms.txt | 2026-12-21 | `484af13da3ae483add05e30741e8146dafa10b4a3c78feb1919a33f28bb869f1` |
| https://docs.meshy.ai/api/v2/openapi.json | 2026-12-21 | `55ad770f7b8528cc006a45da090855c26eb8668d073d32e01c57cb782b809a87` |
| https://docs.meshy.ai/api/migrate-to-v2 (HTML) | 2026-12-21 | `05b189299dec10abdbe7a801bfd31ce5e11e18cfceb6d3ada7eb305d25ba685e` |
| https://docs.meshy.ai/api/migrate-to-v2/reference (HTML) | 2026-12-21 | `923a1b3f758244ce1995e474bb2b17a293c17778a5177ed404d1e140c65c42aa` |

Pages change: re-read the page before relying on a number here, and propose
the correction to this file when it moved. A new price is changed here and in
the tables of `meshy.py`, which prices each request.

## Authentication and transport

(docs.meshy.ai/api/authentication, read 2026-12-21)

- Every request sends `Authorization: Bearer <key>`; keys look like
  `msy_…`. A missing, invalid or expired key is `401`.
- HTTPS only: always call `https://`.
- A key can carry a monthly credit limit and an IP allowlist. A leaked key
  is revoked, not hidden.
- There is no free way to exercise the API: the shared test-mode key was
  retired on 2026-09-16 (docs.meshy.ai/api/deprecations). `meshy.py --dry-run`
  builds and prices the request without sending it.
- Base URL: `https://api.meshy.ai/openapi/v2/`.

## Endpoints

(the page of each endpoint under docs.meshy.ai/api/v2/, read 2026-12-21)

| Name in `meshy.py` | Create | Input |
|--------------------|--------|-------|
| `text-to-3d` | `POST /openapi/v2/text-to-3d` | `prompt` (800 characters at most) |
| `image-to-3d` | `POST /openapi/v2/image-to-3d` | `image_url`: public URL or `data:` URI, JPG/PNG/WebP, 20 MB at most, 32 pixels a side at least |
| `multi-image-to-3d` | `POST /openapi/v2/multi-image-to-3d` | `image_urls`: 1 to 4 views of one object, the first is the front |
| `retexture` | `POST /openapi/v2/retexture` | `input_task_id` or `model_url`, `texture_model`, and exactly one of `texture_prompt`, `texture_image_url`, `multiview_image_urls` |
| `remesh` | `POST /openapi/v2/remesh` | `input_task_id` or `model_url` (GLB, glTF, OBJ, FBX, STL); not a `meshy-t3-preview` model |
| `rigging` | `POST /openapi/v2/rigging` | `input_task_id` or `model_url` (GLB only) |
| `animations` | `POST /openapi/v2/animations` | `rig_task_id` and exactly one of `action_id`, `action_ids` (1 to 10, no repeat), `motion_task_id` |

`input_task_id` with `model_url` is `400`. Whatever endpoint created a task,
`meshy.py` reads it with `GET /openapi/v2/tasks/:id` (see [Tasks](#tasks)), and
the credits left with `GET /openapi/v2/balance` (free of charge). It calls no
v1 route: those that have a v2 version stop on **2027-03-15**, and so do
`mode: preview|refine` on Text to 3D (docs.meshy.ai/api/deprecations).

### What v2 refuses

(docs.meshy.ai/api/migrate-to-v2 and its reference, read 2026-12-21)

A parameter the endpoint does not define is `400` (`parameter_unknown`), and no
task is created. `meshy.py` refuses the names below itself, before it sends
anything:

| Not on v2 | Send instead |
|-----------|--------------|
| `mode`, `preview_task_id` | one call with `texture_model`; or the mesh alone (`should_texture: false`), then `retexture` with its id as `input_task_id` |
| `model_type` | `ai_model` alone picks the model |
| no `texture_model` on a textured request | `texture_model`: there is no default |
| `ai_model` on Retexture | `texture_model` |
| `text_style_prompt`, `image_style_url` | `texture_prompt`, `texture_image_url` |
| `enable_original_uv` | `uv_mode`: `auto` (default), `preserve`, `regenerate` |
| `hd_texture`, `ultra_mode`, `is_a_t_pose` | `texture_resolution: "4k"`, `geometry_resolution: "2k"`, `pose_mode: "t-pose"` |
| `resize_height`, `resize_longest_side`, `origin_at`, `auto_size`, `convert_format_only` on Remesh | the Resize and Convert endpoints, which `meshy.py` does not call |
| `texture_image_url` on Rigging | nothing: the textures of the input are used |

`mode` still runs on Text to 3D until 2027-03-15 and `model_type` is only
deprecated there; `meshy.py` refuses both, so that one request has one price.

### Models

(docs.meshy.ai/api/v2/models, docs.meshy.ai/api/deprecations, read 2026-12-21)

`ai_model` builds the mesh. Name a model rather than `latest`, which moves:

| `ai_model` | What it makes | Faces (`target_polycount`) |
|------------|---------------|----------------------------|
| `meshy-7.5` (`latest`, `meshy-standard-latest`) | dense mesh, often 2 to 3 times the faces of `meshy-7.1` | only with `should_remesh: true`: 100 to 300,000, default 30,000 |
| `meshy-7.1` | dense mesh | the same |
| `meshy-6-lite` | draft, remeshed by default | the same |
| `meshy-t2.5` | clean triangles, for a character to rig | 100 to 30,000, default 15,000 |
| `meshy-t2` | clean triangles, separate parts, fastest | 100 to 15,000, default 4,000 |
| `meshy-t3-preview` (`meshy-smart-topology-latest`) | quads by default, triangles with `topology: "triangle"` | 100 to 15,000 quads, default 7,500; 100 to 30,000 triangles, default 15,000 |

- The last three (Smart Topology) take a text or one image: Multi-Image to 3D
  refuses them. `topology: "quad"` with `meshy-t2` or `meshy-t2.5` is `400`.
  A GLB stores triangles only: quads stay in OBJ and FBX.
- `meshy-6` retires on **2027-01-28**, for meshes and textures: use `meshy-7.5`
  and `meshy-7`. `meshy-7` as `ai_model` retires on **2026-12-31** (Text to 3D
  in one call already refuses it): use `meshy-7.5`. `meshy-7` as
  `texture_model` stays.

### Texture models

(docs.meshy.ai/api/v2/image-to-3d, "Texture models", read 2026-12-21)

| `texture_model` | Resolution | `enable_pbr` | `texture_prompt` | Several reference images |
|-----------------|------------|--------------|------------------|--------------------------|
| `meshy-7` | `2k`, `4k`, `8k` | yes | yes | yes |
| `meshy-n1` | `2k` | no, base colour only | no | yes |
| `meshy-6-lite` | `2k` | yes | yes | no; not on Multi-Image to 3D |

An option the texture model does not take is `400`. Send `texture_prompt` or
`texture_image_url`, never both.

### Parameters that decide a game asset

(docs.meshy.ai/api/v2/text-to-3d, image-to-3d, multi-image-to-3d, read
2026-12-21)

- `should_texture` (default `true`); `false` gives the mesh alone and the
  texture parameters are ignored.
- `should_remesh` (default `false` except on `meshy-6-lite`; ignored by the
  Smart Topology models), then `topology` (`triangle` or `quad`) and
  `target_polycount` or `decimation_mode` (1 ultra … 4 low, overrides the
  polycount).
- `pose_mode`: `a-pose` or `t-pose`, left out for none. A character meant for
  rigging is generated in a set pose.
- `geometry_resolution`: `standard`, `2k`, `4k` (`meshy-7.5` and `meshy-7.1`;
  `4k` on Multi-Image to 3D needs `meshy-7.5`).
- `enable_pbr` (metallic, roughness, normal maps; off by default),
  `texture_resolution` (default `2k`).
- `target_formats`: `glb`, `obj`, `fbx`, `stl`, `usdz`, `3mf`. Absent: GLB
  alone, except on Text to 3D, which then makes every format but `3mf`.
- `auto_size` (AI estimate of real height) with `origin_at` `bottom`
  (default) or `center`.
- `add_low_poly` (`meshy-7.5` only; not with `meshy-n1` or `meshy-6-lite`): a
  second, low-poly model in `output.low_poly`, with a normal map and no colour.
- `moderation`: screens the prompt and images before generating.

### Rigging

(docs.meshy.ai/api/v2/rigging, docs.meshy.ai/api/migrate-to-v2, read 2026-12-21)

- `animation_type`: `biped` (default, a humanoid) or `quadruped`. A weapon or a
  prop is never rigged here. The best input is one character in a T-pose or an
  A-pose.
- At most 380,000 triangles (a quad counts as 2), else `400`; remesh first to
  300,000 or less (150,000 with quads).
- `model_url`: the character must face **+Z**, the glTF forward; another axis
  can give a wrong skeleton even when the task succeeds. No Draco above 100 MB.
- `height_meters` has **no default**: without it the model keeps its own size.
- `skeleton_template` (biped only): `mixamo` (default), `meshyrig`,
  `ue5_mannequin`, `max_biped`, `unity_humanoid`, `maya_human_ik`,
  `blender_rigify_basic_human`, `cc5_hd_neutral_base`, `daz_genesis9`. It sets
  the bone names and hierarchy; the files are in metres.
- `include_fingers` (default `false`) adds finger bones at no extra cost. It
  needs a biped and a triangle mesh (`400` for quads) and works best on clearly
  separated fingers.
- A model that cannot be rigged fails its task (`model_not_riggable`) and is
  refunded.
- Result: `rigged_character_glb_url`, `rigged_character_fbx_url`, and
  `basic_animations` (walking and running, with and without the mesh).

### Animation

(docs.meshy.ai/api/v2/animation, read 2026-12-21)

- Preset actions by `action_id` from the library
  (`GET /openapi/v2/animations/library`, free); the `rig_type` of the action
  must be that of the rig. `action_ids` merges up to 10 clips into one file, in
  the order given, each clip named after the `key` of the library entry.
- `post_process.operation_type`: `change_fps` (`24`, `25`, `30`, `60`),
  `fbx2usdz`, `extract_armature`.
- The rigging task must still have its files: animate before its `expires_at`.
- Result: `animation_glb_url`, `animation_fbx_url`, and the processed files.

## Tasks

(docs.meshy.ai/api/v2/tasks, docs.meshy.ai/api/task-lifecycle, read 2026-12-21)

- A create answers `202` with the task object: its id is `id` (Text to 3D also
  repeats it in `result`). Statuses: `PENDING`, `IN_PROGRESS`, then `SUCCEEDED`
  or `FAILED`; `CANCELED` is final too, though no v2 task uses it.
- Read a task of any endpoint with `GET /openapi/v2/tasks/:id`; a task created
  on v1 is there too, under the same id and with its v1 parameter names. The
  results are in `output` (`model_urls`, `texture_urls`; the file names of
  [Rigging](#rigging) and [Animation](#animation) directly), `null` until the
  task succeeds, and a file or map that was not produced is `null`. `input`
  holds the parameters sent, `task_error` is `null` unless the task failed, and
  the signed URLs stop at `expires_at`.
- Poll that `GET`, waiting `Retry-After` seconds between polls (5
  when absent); `429` and `5xx` on a poll are not task failures.
- Wait at least **60 minutes** from `created_at` before giving up; a client
  timeout does not cancel the task. Keep the task id, never create it again.
- A create that timed out or returned `5xx` may still have created the
  task, and each create is a new, charged task: list the newest tasks
  (`meshy.py list`) before creating it again. A `4xx` created nothing.
- `GET /openapi/v2/tasks?type=<type>&page_size=10&sort_by=-created_at`
  answers `{"data": [task, …], "has_more": bool}`, newest first. `type` is
  the task's own type: `rig` for rigging and `animate` for animations, the
  other endpoint names unchanged. `meshy.py balance` reads
  `GET /openapi/v2/balance` (`balance`, `monthly_credits`,
  `permanent_credits`, `monthly_resets_at`).
- Credits are charged at creation; a failed task is refunded. `DELETE` refunds
  a `PENDING` task (`409` once `IN_PROGRESS`).
- Timestamps are Unix **milliseconds**. Each task reports
  `consumed_credits`, net of refunds.
- Typical times: Image to 3D with 2K textures 65 s on `meshy-7.5`, 45 s on
  `meshy-t2.5`; mesh alone 25 s and 15 s; Retexture 35 s, Remesh 75 s,
  rigging 15 s, animation 10 s.

## Credits per request

(docs.meshy.ai/api/pricing, read 2026-12-21)

`meshy.py --dry-run` prints the price of the request it builds, from this
table: show that number, never one worked out by hand.

| `ai_model` on Text, Image or Multi-Image to 3D | Mesh only | 2K or 4K textures | 8K textures |
|------------------------------------------------|-----------|-------------------|-------------|
| `meshy-7.5` (`latest`), `meshy-7.1`, `meshy-6` | 20 | 30 | 35 |
| `meshy-6-lite` | 5 | 15 | 20 |
| `meshy-t2`, `meshy-t2.5` (not on Multi-Image) | 5 | 15 | 20 |
| `meshy-t3-preview`, `meshy-smart-topology-latest` (not on Multi-Image) | 10 | 20 | 25 |

| Request | Credits |
|---------|---------|
| Ultra geometry (`geometry_resolution` `2k` or `4k`) | +5 |
| Low-poly model (`add_low_poly`) | +10 |
| Retexture, 2K or 4K / 8K | 10 / 15 |
| Remesh | 5 |
| Rigging | 5 |
| Animation | 3 per action |

The texture model does not change the price. A mesh alone, then a Retexture,
costs the same as the textured model in one call.

## Limits and retention

(docs.meshy.ai/api/rate-limits, docs.meshy.ai/api/asset-retention,
docs.meshy.ai/api/v2/errors, read 2026-12-21)

- Requests per second: 20 on Pro, Premium, Ultra and Studio, 100 on
  Enterprise. Concurrent tasks: Pro 10, Premium 30, Ultra 100, Studio 60 (20
  on some older plans), Enterprise 100 by default. Every request counts,
  polls included; a team's keys share one budget. Over the limit: `429`; a
  concurrency `429` (`pending_task_limit_reached`) has no `Retry-After`.
- The API needs a Pro plan or higher: on the Free plan, most requests that
  create a task return `402` (`plan_upgrade_required`).
- Generated files are kept **3 days** (14 on a Studio team, no limit on
  Enterprise), behind signed URLs on `assets.meshy.ai` that stop at the task's
  `expires_at`: download them, and keep the task id.

## Unverified

Looked for in the pages above on 2026-12-21 and not found:

- the full list of bones, the hierarchy, the rest pose and the finger chains of
  each `skeleton_template` (the pages give the template names, 28 bones without
  fingers for `mixamo` and `meshyrig`, and their four tip bones): read them from
  the rigged GLB (`meshy.py inspect`), never from memory;
- the unit and the up axis of a generated GLB beyond what glTF 2.0 states
  (metres, +Y up, front +Z), and where the origin sits without `auto_size`;
- what the "machine-readable metadata, digital watermarks, or other
  identifiers" of the terms are in a GLB, and so which GLB field must
  survive an import (see `licence-policy.md`).
