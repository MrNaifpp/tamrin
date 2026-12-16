// Naif's prompts for OpenAI image edits. Copy is fixed by him: change wording
// only after looking at real results with him on the sandbox project.

// The player card: his first photo becomes a studio portrait.
export const CARD_PROMPT = `Use the uploaded image(s) only as a facial identity reference.

Ignore the original lighting, pose, background, camera angle, and clothing from the input images. Extract only the person's facial identity and reconstruct it in a new professional football-style media portrait.

Create a bright, clean, professional sports studio portrait similar to official player profile photos used by football clubs and league websites.

Composition:
Centered portrait, framed from mid-torso to slightly above the head. The subject faces forward with squared shoulders. Eye-level camera perspective using an 85mm portrait lens look.

Expression:
Natural, confident, friendly expression with a subtle relaxed smile. The portrait should feel welcoming and professional.

Lighting:
Use bright high-key studio lighting similar to professional sports media day photography.

– soft frontal key light illuminating the entire face
– balanced fill lighting to eliminate heavy shadows
– gentle rim light behind shoulders for separation
– even illumination across the face and jersey
– bright and lively atmosphere

Avoid dramatic lighting, deep shadows, or cinematic darkness.

Background:
Clean bright studio background with a soft light gradient (light gray, off-white, or very light neutral tone). The background should feel fresh and modern.

Clothing:
Dress the subject in a neutral dark-gray athletic sports shirt with no logos or branding. Modern breathable sports fabric texture.

Facial accuracy:
Reconstruct the person’s facial identity with extremely high fidelity to the reference photos. Preserve bone structure, eyes, nose, mouth, facial hair, and proportions. Maintain natural skin texture and realistic details.

Color grading:
Bright, clean professional sports portrait color grading with natural skin tones and soft contrast. The image should feel vibrant, polished, and professional.

Quality:
Ultra-high resolution (4K or higher). Extremely sharp focus on the eyes and face with natural photographic detail.

Rules:
Use the reference images only to reconstruct the person's face. Do not copy lighting, pose, colors, or clothing from the original photos.
The final result should look like an official player portrait photographed in a professional studio.
bright high-key sports studio photography, clean commercial lighting, friendly professional athlete portrait`;

// Man of the match: the same studio portrait, but celebrating a goal and
// sweating (Naif, 2026-12-09). The reference image is his card portrait.
export const AWARD_PROMPT = `Use the uploaded image(s) only as a facial identity reference.

Ignore the original lighting, pose, background, camera angle, and clothing from the input images. Extract only the person's facial identity and reconstruct it in a new professional football-style media portrait.

Create a bright, clean, professional sports studio portrait similar to official player profile photos used by football clubs and league websites.

Composition:
Centered portrait, framed from the waist to well above the raised hand, so the whole arm and hand are inside the frame. Eye-level camera perspective using an 85mm portrait lens look.

Pose:
Goal celebration. The subject raises one arm high in the air, fist clenched, like a footballer who has just scored, chest out and body full of energy.

Expression:
Joyful, fired-up goal-celebration expression, big smile or shouting in celebration, eyes full of excitement.

Sweat:
Visible natural sweat on the forehead, temples, neck and arms, with slightly damp hair and a light sheen on the skin, as right after a hard match. Realistic, not exaggerated.

Lighting:
Use bright high-key studio lighting similar to professional sports media day photography.

– soft frontal key light illuminating the entire face
– balanced fill lighting to eliminate heavy shadows
– gentle rim light behind shoulders for separation
– even illumination across the face and jersey
– bright and lively atmosphere

Avoid dramatic lighting, deep shadows, or cinematic darkness.

Background:
Clean bright studio background with a soft light gradient (light gray, off-white, or very light neutral tone). The background should feel fresh and modern.

Clothing:
Dress the subject in a neutral dark-gray athletic sports shirt with no logos or branding. Modern breathable sports fabric texture.

Facial accuracy:
Reconstruct the person’s facial identity with extremely high fidelity to the reference photos. Preserve bone structure, eyes, nose, mouth, facial hair, and proportions. Maintain natural skin texture and realistic details.

Color grading:
Bright, clean professional sports portrait color grading with natural skin tones and soft contrast. The image should feel vibrant, polished, and professional.

Quality:
Ultra-high resolution (4K or higher). Extremely sharp focus on the eyes and face with natural photographic detail.

Rules:
Use the reference images only to reconstruct the person's face. Do not copy lighting, pose, colors, or clothing from the original photos.
The face must stay the same person as the reference; the pose, expression and sweat must not change facial identity.
The final result should look like an official player portrait photographed in a professional studio.
bright high-key sports studio photography, clean commercial lighting, goal celebration, man of the match athlete portrait`;
