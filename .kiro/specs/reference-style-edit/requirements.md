# Requirements Document

## Introduction

"Match a reference" lets a creator pick one edited video whose style they like (the Reference_Video) and get an edit of their own project clips in that style and structure. The creator either picks the video from the phone's gallery or files, or shares the video file into StoryForge from another app. StoryForge measures the reference on the phone, shows in plain words what it found, and sets the project's existing edit settings and switches to follow it: the cut rhythm, the zoom and framing, the transitions, the subtitle style, the headline, the pictures, the music, the colour look and the format. The edit opens with the creator's strongest line and comes close to the reference's length. The creator's own story, words and order of clips stay as they are. The result is a normal StoryForge edit: the same preview, timeline and export as today, fully editable, with undo and a way back to the edit the user had before. StoryForge copies the style and structure only. No footage, sound, music or words from the reference reach the user's video.

The feature is an addition to the editor. Projects that never use it behave exactly as before. The first release goes to 100 testers, each running up to 3 reference matches a day, with a Beta label.

### Scope

In scope:

- One Reference_Video per analysis, picked from files on the phone (gallery or file picker) or shared as a video file into StoryForge from another app (Android share, ACTION_SEND with a video type), 5 to 180 seconds long.
- The project's existing clips as the raw material.
- Ten Style_Dimensions: Pacing, Zoom and framing, Transitions, Subtitles, Headline, Pictures, Music, Colour, Format, Structure.
- Transitions: cross-dissolve, fade through black or white, zoom transition, slide or push, and flash, detected at the reference's Shot_Boundaries and reproduced at the Styled_Edit's Shot_Boundaries, drawn the same in preview and export.
- Subtitles: matching the reference to the nearest of the 19 Subtitle_Styles of the app, then setting the three Subtitle_Colour_Slots and the words shown at once to the measured values.
- Structure: the user's strongest line moved to the start, and switchable trims of the least important whole lines to come close to the reference's length.
- A "Not matched" list of what StoryForge saw in the reference but cannot reproduce.
- Saved styles: a matched style kept on the phone under a name and reused in later projects.
- Capacity for 100 active users with up to 3 reference matches each per day, with a load test, phone timing and battery targets, and explicit release-readiness rules.
- Engine and editor extensions needed to reproduce measured values: framing changes at word boundaries that remove no time, punch-in strength and frequency, music ducking depth, a warmth/contrast/saturation adjustment, a face position target, a headline shown from the start, one line played out of recording order (the hook), line-level length trims, transitions drawn from the plan in preview and export, the choice of the nearest Subtitle_Style, and receiving a shared video file.

Out of scope:

- Downloading references from Instagram, YouTube, TikTok or any other link, and any network fetch of a link a user shares or pastes. Platform terms do not allow downloading other people's videos, so the user supplies a video file already on the phone.
- Copying the reference's story outline or script, reordering clips other than moving the hook line, and adding content when the clips are shorter than the reference.
- Effects the engine does not have: transitions other than the five supported kinds and the hard cut (for example shape wipes, glitch, spin, 3D and light-leak transitions), animated text and motion graphics, stickers, exact fonts beyond the bundled font families, speed changes, sound effects, camera moves within a shot and split screens. These appear in the Not matched list.
- Copying anything from the reference: footage, B-roll, music, sound or on-screen words.
- Cloud analysis of the reference, and iOS (the Android engine comes first, as for the rest of the app).

### Decisions and assumptions

1. **Where the reference is processed:** entirely on the phone. No part of the Reference_Video (pictures, sound, on-screen text) is uploaded, so the reference needs no upload consent. A later change that sends any part of a reference off the phone must first add consent before upload, deletion after analysis, per-user quotas and a cost cap to this document.
2. **Style and structure** (confirmed by the owner). Structure covers what can be seen on the phone: the opening and the length. StoryForge does not read the reference's speech, so the reference's story outline is not copied, and the user's own story, words and clip order are kept. The opening follows the short-video habit of starting with the strongest line (the Hook_Line the editorial AI pass already picks).
3. **Length:** the Structure dimension brings the edit within 15% of the reference's length by switching on retake and off-topic cuts, then trimming the least important whole lines. Trims stop at 60% of the speech, never touch the Hook_Line, and each trim is switchable. StoryForge adds nothing when the clips are shorter than the reference.
4. **New cloud work:** only the Line_Priorities request for the Structure dimension. The request uses the user's own transcript, which the server already holds from the clip analysis. The request runs at most once per set of clip analyses, has its own per-user daily limit (at least 3, set to 5 for the first release) and stops at a daily spend cap. The Gemini key is billed directly to the owner.
5. **Saved styles are in scope** (confirmed by the owner). A Saved_Style is a few numbers kept on the phone, so a later project needs no reference video.
6. Measured dimensions start switched on in the Style_Summary because the user asked to follow the reference. Nothing changes in the edit until the user taps Apply.
7. The headline text is the Hook_Caption that the existing editorial AI pass writes from the user's own transcript. Without a Hook_Caption the Headline dimension is partly matched.
8. Pictures come from the existing picture suggestions and the user's own photos. The style decides how many are on, the layout and the time on screen.
9. Music is the user's own track. The style sets music on or off, the level and the ducking. Without a track the Style_Summary asks the user to choose one.
10. The reference's on-screen text is read only to measure the subtitle and headline look, then discarded.
11. The Reference_Low_End_Phone has 3 GB of RAM and is named in the test plan (ENGINEERING.md already asks for measurements on a 3 GB phone). The Reference_Main_Phone (Samsung Galaxy Z Flip 4) stays the main test phone.
12. Limits and tolerances in this document are first-version targets. If the evaluation shows a target is wrong, the target changes here first.
13. The feature carries a Beta label. It goes to the 100 testers once the Release_Gate checks pass (all automated tests, the Synthetic_Reference accuracy tests including transitions, the device timing and battery tests and the load test). The Beta label is removed only after the human evaluation (Requirement 25) passes. That evaluation needs the owner to supply or approve 20 real reference videos, following docs/AI_EVALUATION.md.
14. **Share into StoryForge** (confirmed by the owner). Links to Instagram, YouTube, TikTok and similar sites stay out of scope for legal reasons: platform terms do not allow downloading other people's videos and StoryForge makes no network fetch of a link. The user can instead share a saved video file into StoryForge from another app, or pick it from the gallery or files. A shared plain link produces a message that explains how to save the video to the phone first (the platform's own save or download option where it offers one, or a screen recording).
15. **Transitions are in scope** (confirmed by the owner) for five common kinds. A transition is drawn on frames the Styled_Edit already shows, centred on the Shot_Boundary, so it removes no speech and changes neither the duration nor the audio. Other transition kinds stay in the Not matched list.
16. **Capacity** (confirmed by the owner). The first release serves 100 active users running up to 3 matches a day each (300 matches a day). Analysis runs on the phone, so the only server load is one Line_Priorities request per match. The server is one 2 GB AWS Lightsail instance running the API and the Celery workers, with Gemini as the AI provider. A load test must prove the response targets in Requirement 21.
17. **Subtitle styles:** the app has 19 Subtitle_Styles, each a Subtitle_Preset. The Style_Analyzer picks the nearest preset from measurable features. The exact font cannot be measured, so the nearest bundled font family is used and a clear font difference goes to the Not matched list.

## Glossary

- **StoryForge_App**: the Flutter app and its native Android media engine on the user's phone.
- **StoryForge_Server**: the FastAPI backend and Celery workers, run on one 2 GB AWS Lightsail instance, with Gemini as the AI provider.
- **Editor**: the StoryForge_App's editor screen (editor v2) with its preview, timeline, chips, sheets, undo and redo.
- **Reference_Video**: the one edited video file the user picks or shares as the style example. A Reference_Video is never a project clip.
- **Share_Intent**: an Android share (ACTION_SEND) that hands one video file or one piece of text from another app to the StoryForge_App.
- **Link_Share**: a Share_Intent that carries text, such as a web link, and no video file.
- **Raw_Clips**: the project's existing clips (videos and photos) in their joining order.
- **Style_Analyzer**: the part of the StoryForge_App that measures a Reference_Video on the phone and produces a Style_Profile.
- **Style_Applier**: the part of the StoryForge_App that turns a Style_Profile into Edit_Settings values, per-item switches and the project's output format.
- **Style_Summary**: the screen that lists, for one Style_Profile, each Style_Dimension's status and switch, the Not_Matched_Items, and the Apply, Save style and Remove style actions.
- **Style_Profile**: the measured values of every Style_Dimension, the Dimension_Statuses, the Not_Matched_Items, a schema version, the analysis date and a style name. A Style_Profile holds numbers and categories only.
- **Style_Profile_Printer**: the code that writes a Style_Profile as JSON.
- **Style_Profile_Parser**: the code that reads Style_Profile JSON back into a Style_Profile.
- **Style_Dimension**: one group of style values that is applied or switched off as a unit: Pacing, Zoom_And_Framing, Transitions, Subtitle_Look, Headline, Pictures, Music, Colour_Look, Format, Structure.
- **Dimension_Status**: Matched; Partly_Matched (applied, with a reason the result differs from the reference); or Not_Measured (the Style_Analyzer could not measure the dimension, with a reason).
- **Not_Matched_Item**: an element found in the Reference_Video that the engine cannot reproduce or the Raw_Clips cannot supply, with a Plain_Language_Line reason.
- **Saved_Style**: a Style_Profile kept on the phone under a user-given name for reuse in any project.
- **Rights_Confirmation**: the user's confirmation that the Reference_Video is used only as style inspiration.
- **Edit_Settings**: the project's existing user choices (EditSettings in edit_settings.dart), including per-item switches, with undo and redo history.
- **Render_Plan**: the manifest v2 document built in Dart (render_plan.dart) that drives both preview and export.
- **Automatic_Edit**: the edit StoryForge makes from the clip analysis, the editorial AI pass and the default Edit_Settings.
- **Styled_Edit**: the project's edit while a Style_Profile is applied.
- **Pre_Style_Settings**: the Edit_Settings and output format of the project just before the Style_Applier applied a Style_Profile.
- **Shot**: a continuous run of frames between two visual cuts, counting cuts to and from full-screen pictures. A transition between two Shots counts as one Shot_Boundary.
- **Shot_Boundary**: the moment one Shot ends and the next begins. In a Styled_Edit, every segment join of the Render_Plan, every Framing_Change and every start and end of a full-screen picture.
- **Average_Shot_Length**: a video's duration divided by the video's number of Shots.
- **Speaker_Shot**: a Shot in which the speaker's face is visible.
- **Punch_In**: a Shot_Boundary between two Speaker_Shots where the face height changes by more than 5%.
- **Punch_In_Rate**: the share of Shot_Boundaries between two Speaker_Shots that are Punch_Ins.
- **Punch_In_Strength**: the median ratio of the larger to the smaller face height across all Punch_Ins.
- **Framing_Change**: a switch between the wide and the close framing at a moment of a Raw_Clip, with no time removed.
- **Hard_Cut**: a Shot_Boundary with no transition.
- **Transition_Kind**: one of five kinds of transition at a Shot_Boundary: Cross_Dissolve (the outgoing and incoming pictures blend), Fade_Through_Colour (the picture fades to black or white and then to the incoming picture), Zoom_Transition (a scale push between the two Shots), Slide_Push (the incoming picture pushes the outgoing picture sideways or up) and Flash (one bright frame at the join).
- **Transition_Rate**: for one Transition_Kind, the share of a video's Shot_Boundaries that use that kind. The rates of the five kinds and of Hard_Cuts add up to 1.
- **Transition_Duration**: the time from the start to the end of one transition, in seconds.
- **Subtitle_Style**: one of the 19 subtitle styles of the StoryForge_App: Bold white, Yellow highlight (the default), Boxed, Minimal, Hormozi, Minimal Clean, Karaoke Word-by-Word, MrBeast, Cinematic, Kinetic Typography, Keyword Highlight, Bubble Box, Typewriter, Speaker-Based, Bounce Captions, Emoji-Enhanced, Gradient, 3D Captions and Bilingual.
- **Subtitle_Preset**: the fixed set of values of one Subtitle_Style: font family, Uppercase, size, highlight mode, effect, box, outline, gradient, 3D depth and words shown at once (the SubtitleLook preset in subtitle_look.dart).
- **Subtitle_Features**: the values the Style_Analyzer can measure on Reference_Subtitles: Uppercase, box (none, block or bubble), outline (present or absent), highlight mode (none, spoken word, karaoke fill or keywords), median words shown at once, word-by-word reveal (none, pop, bounce or typewriter), gradient fill, 3D depth and a coarse font family class.
- **Subtitle_Colour_Slots**: the three colours the user can set for any Subtitle_Style: text, highlight and back. The back slot is the outline, the box or the 3D depth colour, whichever the Subtitle_Style has.
- **Reference_Subtitles**: on-screen text in a Reference_Video that changes in step with the speech.
- **Uppercase**: subtitles shown in capital letters.
- **Word_Boundary**: the moment between two consecutive words of a Raw_Clip's transcript.
- **Transcript_Line**: one numbered line (segment) of the project's transcript, as the editorial AI pass uses the transcript today.
- **Kept_Pause**: a silent gap of 0.05 to 2 seconds between two runs of speech in a video.
- **Pace**: the existing silence setting: Natural (keeps 0.35 s), Tight (keeps 0.20 s) or Very tight (keeps 0.10 s).
- **Headline**: on-screen text in the first 3 seconds of a video that stays at least 1.5 seconds and does not follow the speech word by word.
- **Hook_Line**: the Transcript_Line the editorial AI pass picks as the strongest opening.
- **Hook_Caption**: the opening caption the editorial AI pass writes for the Hook_Line (the existing caption with the hook mark).
- **Line_Priorities**: a rank for every Transcript_Line of a project, from the StoryForge_Server's editorial AI, of how much the line matters to the story.
- **Length_Trim**: a switchable cut of one or more whole Transcript_Lines, added by the Structure dimension to bring the edit near the reference's length.
- **Picture_Rate**: the number of pictures or footage shown over or instead of the speaker, per minute of video.
- **Look_Measures**: brightness (mean luma, 0 to 1), contrast (standard deviation of luma), saturation (mean saturation, 0 to 1) and warmth (mean red minus mean blue, -1 to 1), measured over Speaker_Shots.
- **Synthetic_Reference**: a test video made from test clips with a known Style_Profile, by the StoryForge engine or a test script.
- **Style_Test_Harness**: the test tools that make Synthetic_References and compare measured values with known values.
- **Load_Test_Harness**: the test tools that send Line_Priorities requests to the StoryForge_Server the way 100 users would and record the waiting times, errors and memory use.
- **Evaluation_Set**: at least 20 real reference videos that the owner supplied or approved, each with human-labelled style values.
- **Release_Gate**: the checklist the team runs before a build goes to the testers and before the Beta label is removed.
- **Reference_Main_Phone**: the Samsung Galaxy Z Flip 4, the main test phone.
- **Reference_Low_End_Phone**: an Android phone with at most 3 GB of RAM, named in the test plan.
- **Problem_Message**: an on-screen message that states what is wrong and what the user can do next, including the limit when a limit applies.
- **Plain_Language_Line**: one sentence of at most 15 words that describes what the user sees or hears, uses seconds, counts, percentages or decibels for numbers, and uses no Glossary term.

## Requirements

### Requirement 1: Choose a reference video

**User Story:** As a creator, I want to pick or share an edited video whose style I like from my phone, so that StoryForge can edit my own clips in that style.

#### Acceptance Criteria

1. WHERE a project has at least one video clip, THE Editor SHALL offer a "Match a reference" action.
2. WHEN the user chooses "Match a reference", THE StoryForge_App SHALL show the accepted length (5 to 180 seconds) and a note that the reference must be a video file saved on the phone and cannot be a link, before the system file picker opens.
3. WHEN the user continues from the note, THE StoryForge_App SHALL open the system file picker for one video file from the phone's gallery or files.
4. THE StoryForge_App SHALL accept exactly one Reference_Video per style analysis.
5. THE StoryForge_App SHALL take Reference_Videos only from files picked on the phone and from video files shared into the StoryForge_App by a Share_Intent.
6. THE Style_Applier SHALL use the project's existing clips as the Raw_Clips.
7. THE StoryForge_App SHALL keep the Reference_Video out of the project's clip list, timeline, Render_Plan and export.
8. THE StoryForge_App SHALL read the Reference_Video file without changing, moving or deleting the file.
9. WHEN another app shares one video file into the StoryForge_App by a Share_Intent, THE StoryForge_App SHALL show the list of projects that have at least one video clip and let the user choose the project for the reference.
10. WHEN the user has chosen a project for a shared video file, THE StoryForge_App SHALL continue in the same flow as a picked file, starting with the length and file note, then the Rights_Confirmation.
11. THE StoryForge_App SHALL read a shared video file from the location the sharing app provides, without making a full copy of the file.
12. IF a Share_Intent carries more than one video file, THEN THE StoryForge_App SHALL show a Problem_Message that only one reference video can be used at a time, and offer to pick one file.
13. IF a Share_Intent carries a video file while no project has a video clip, THEN THE StoryForge_App SHALL show a Problem_Message that the reference needs a project with at least one video clip.

### Requirement 2: Check the reference and explain problems

**User Story:** As a creator, I want to know at once when a video cannot be used as a reference and why, so that I can pick another one.

#### Acceptance Criteria

1. IF the phone cannot read or decode the Reference_Video, THEN THE StoryForge_App SHALL show a Problem_Message that the video cannot be read and offer to pick another video.
2. IF the Reference_Video has no video track, THEN THE StoryForge_App SHALL show a Problem_Message that the file has no picture.
3. IF the Reference_Video is longer than 180 seconds, THEN THE StoryForge_App SHALL show a Problem_Message with the video's length and the 180-second limit, and start no analysis.
4. IF the Reference_Video is shorter than 5 seconds, THEN THE StoryForge_App SHALL show a Problem_Message with the video's length and the 5-second minimum, and start no analysis.
5. IF the phone denies read access to the Reference_Video, THEN THE StoryForge_App SHALL show a Problem_Message asking the user to pick the file again.
6. IF the Reference_Video has no audio track or only silence, THEN THE Style_Analyzer SHALL mark the Kept_Pause length and the Music dimension as Not_Measured with the reason that the video has no sound.
7. IF the Style_Analyzer finds no speech in the Reference_Video, THEN THE Style_Analyzer SHALL mark the Kept_Pause length and the music ducking as Not_Measured with the reason that no speech was found.
8. IF the Style_Analyzer finds no face in the Reference_Video, THEN THE Style_Analyzer SHALL mark the Zoom_And_Framing dimension as Not_Measured with the reason that no speaker's face was found.
9. IF the Reference_Video's shape differs from the shape of the project's output format, THEN THE Style_Summary SHALL name both shapes and state how the Format dimension handles the difference.
10. IF the Reference_Video is HDR, THEN THE Style_Analyzer SHALL measure the Look_Measures on frames converted to standard dynamic range.
11. IF the Style_Analyzer measures no Style_Dimension, THEN THE StoryForge_App SHALL show a Problem_Message that the video cannot be used as a reference, with the reasons, and leave the project unchanged.
12. IF a Link_Share reaches the StoryForge_App, THEN THE StoryForge_App SHALL show a Problem_Message that links cannot be used as a reference, and explain how to save the video to the phone first: the platform's own save or download option where the platform offers one, or a screen recording.
13. IF a Link_Share reaches the StoryForge_App, THEN THE StoryForge_App SHALL make no network request to the link.
14. IF the Reference_Video has fewer than 4 Shot_Boundaries, THEN THE Style_Analyzer SHALL mark the Transitions dimension as Not_Measured with the reason that the video has too few cuts to tell.

### Requirement 3: Rights and privacy

**User Story:** As a creator, I want the reference to stay on my phone and nothing from it to end up in my video, so that I respect the original creator and keep my data private.

#### Acceptance Criteria

1. WHEN the user has picked or shared a Reference_Video, THE StoryForge_App SHALL ask for the Rights_Confirmation before the analysis starts.
2. IF the user declines the Rights_Confirmation, THEN THE StoryForge_App SHALL close the reference flow, start no analysis and leave the project unchanged.
3. THE Style_Analyzer SHALL analyse the Reference_Video on the phone.
4. THE StoryForge_App SHALL keep every picture, sound and on-screen text of the Reference_Video on the phone.
5. THE Style_Profile SHALL contain only measured numbers and categories, Dimension_Statuses, Not_Matched_Items, the schema version, the analysis date and the style name.
6. WHEN the analysis finishes, fails or is cancelled, THE Style_Analyzer SHALL delete every temporary file made from the Reference_Video before reporting the outcome.
7. THE Render_Plan of a Styled_Edit SHALL reference only the Raw_Clips, files the user added (pictures, GIFs, videos, music) and pictures from StoryForge's picture suggestions.
8. THE Styled_Edit SHALL take every subtitle and headline word from the Raw_Clips' transcript, from the editorial AI pass grounded in that transcript, or from the user's own text edits.
9. THE StoryForge_App SHALL scrub the Reference_Video's file name, path, URI and on-screen text from logs, crash reports and problem reports.

### Requirement 4: Pacing

**User Story:** As a creator, I want my edit to cut as often as the reference and keep pauses as short as the reference, so that my video has the same rhythm.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL count the Reference_Video's Shots and compute the Reference_Video's Average_Shot_Length.
2. THE Style_Analyzer SHALL measure the median Kept_Pause length of the Reference_Video.
3. WHEN the Pacing dimension is applied, THE Style_Applier SHALL set the Pace whose kept silence is nearest to the Reference_Video's median Kept_Pause length.
4. WHERE the Pacing and Zoom_And_Framing dimensions are both on, WHEN the Style_Applier applies a Style_Profile with a Punch_In_Rate above zero, THE Style_Applier SHALL add Framing_Changes at Word_Boundaries until the Styled_Edit's Average_Shot_Length is at most 1.2 times the Reference_Video's or no Word_Boundary remains at least 0.8 seconds from every other Shot_Boundary.
5. THE Style_Applier SHALL place each added Framing_Change at least 0.8 seconds from every other Shot_Boundary of the Styled_Edit.
6. FOR ALL Styled_Edits, removing the added Framing_Changes SHALL leave the Styled_Edit's duration unchanged (invariant).
7. IF the Styled_Edit's Average_Shot_Length differs from the Reference_Video's by more than 20% after the Pacing dimension is applied, THEN THE Style_Summary SHALL show Pacing as Partly_Matched with both values in seconds and the reason.

### Requirement 5: Zoom and framing

**User Story:** As a creator, I want my edit to punch in and frame me like the reference, so that my video feels as lively as the one I like.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL measure the Reference_Video's Punch_In_Rate.
2. THE Style_Analyzer SHALL measure the Reference_Video's Punch_In_Strength.
3. THE Style_Analyzer SHALL classify the Reference_Video's framing as Fill (the picture covers the whole frame) or Fit (bars cover more than 5% of the frame along two opposite edges).
4. THE Style_Analyzer SHALL measure the median centre of the speaker's face as fractions of the frame's width and height.
5. WHEN the Zoom_And_Framing dimension is applied, THE Style_Applier SHALL make the Styled_Edit's Punch_In_Rate within 0.15 of the Reference_Video's Punch_In_Rate.
6. WHEN the Zoom_And_Framing dimension is applied, THE Style_Applier SHALL set the close framing's zoom to the Punch_In_Strength, limited to 1.05 to 1.40.
7. WHEN the Zoom_And_Framing dimension is applied for a Reference_Video without Punch_Ins, THE Style_Applier SHALL switch auto-zoom off.
8. WHEN the Zoom_And_Framing dimension is applied, THE Style_Applier SHALL set the project to fill the frame for a Fill reference and to fit the frame for a Fit reference.
9. WHEN the Zoom_And_Framing dimension is applied, THE Style_Applier SHALL place the speaker's face centre at the Reference_Video's face centre, as far as each Raw_Clip's picture reaches without showing an edge.
10. WHILE the project uses the Video format, THE Style_Summary SHALL show Zoom_And_Framing as Partly_Matched with the reason that the Video format keeps whole frames.
11. IF the Reference_Video's Punch_In_Strength is outside 1.05 to 1.40, THEN THE Style_Summary SHALL show Zoom_And_Framing as Partly_Matched with the reference's zoom and the applied zoom.

### Requirement 6: Subtitle look

**User Story:** As a creator, I want my subtitles to look like the reference's, so that my video reads with the same rhythm and style.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL detect whether the Reference_Video has Reference_Subtitles.
2. THE Style_Analyzer SHALL measure the Subtitle_Features of the Reference_Subtitles: Uppercase, box, outline, highlight mode, median words shown at once, word-by-word reveal, gradient fill and 3D depth.
3. THE Style_Analyzer SHALL classify the letter shapes of the Reference_Subtitles into the nearest bundled font family, as a coarse font family class.
4. THE Style_Analyzer SHALL choose the Subtitle_Style whose Subtitle_Preset differs from the measured Subtitle_Features in the fewest features, and SHALL resolve a tie in favour of the Subtitle_Style listed first in the style picker.
5. THE Style_Analyzer SHALL choose Speaker-Based only WHEN the Reference_Subtitles show a speaker's name, Emoji-Enhanced only WHEN the Reference_Subtitles show emojis, and Bilingual only WHEN the Reference_Subtitles show two lines in two languages, and SHALL otherwise choose the nearest of the other 16 Subtitle_Styles.
6. THE Style_Analyzer SHALL measure the Reference_Subtitles' text colour, the highlight colour (for highlight modes other than none) and the back colour (the outline, box or 3D depth colour of the chosen Subtitle_Style).
7. THE Style_Analyzer SHALL measure the Reference_Subtitles' centre as fractions of the frame's width and height, and the text height as a fraction of the frame height.
8. THE Style_Analyzer SHALL classify the Reference_Subtitles as Uppercase when at least 80% of the Latin letters are capitals.
9. THE Style_Analyzer SHALL measure the Subtitle_Features of Reference_Subtitles in Latin and Devanagari script.
10. IF the Reference_Subtitles use a script other than Latin or Devanagari, THEN THE Style_Analyzer SHALL mark Subtitle_Look as Not_Measured with the reason that subtitles in this script cannot be read yet.
11. WHEN the Subtitle_Look dimension is applied, THE Style_Applier SHALL switch subtitles on for a reference with Reference_Subtitles and off for a reference without Reference_Subtitles.
12. WHEN the Subtitle_Look dimension is applied, THE Style_Applier SHALL set the Subtitle_Style to the chosen Subtitle_Style, with the font family of its Subtitle_Preset.
13. WHEN the Subtitle_Look dimension is applied, THE Style_Applier SHALL set the words shown at once to the measured median, limited to 1 to 6.
14. WHEN the Subtitle_Look dimension is applied, THE Style_Applier SHALL set the text, highlight and back Subtitle_Colour_Slots to the measured colours.
15. WHEN the Subtitle_Look dimension is applied, THE Style_Applier SHALL set the subtitle position within 0.2 to 0.8 of the frame width and 0.1 to 0.95 of the frame height, and the size within 0.6 to 1.8 times the standard size.
16. WHERE the applied Subtitle_Style or the Uppercase setting is on, THE Editor SHALL show the Latin letters of subtitles as capitals and leave other scripts unchanged.
17. THE Style_Applier SHALL apply the words shown at once to original and dubbed subtitles.
18. IF the font family class of the Reference_Subtitles differs clearly from the font family of the chosen Subtitle_Style, THEN THE Style_Profile SHALL include a Not_Matched_Item stating that the reference's exact font is not available.
19. IF a measured subtitle value is outside the limits of the words shown at once or of the position and size, THEN THE Style_Summary SHALL show Subtitle_Look as Partly_Matched with the reference's value and the applied value.

### Requirement 7: Headline

**User Story:** As a creator, I want an opening headline like the reference's, written from what I say, so that my video opens as strongly as the reference.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL detect whether the Reference_Video shows a Headline.
2. THE Style_Analyzer SHALL measure how long the Headline stays on screen, in seconds.
3. THE Style_Analyzer SHALL detect whether the Reference_Video shows headline-style text after the first 3 seconds.
4. WHEN the Headline dimension is applied to a reference with a Headline, THE Style_Applier SHALL show the Hook_Caption from the start of the Styled_Edit for the Headline's measured duration, limited to 1.5 to 6 seconds.
5. WHEN the Headline dimension is applied to a reference without a Headline, THE Style_Applier SHALL switch the Hook_Caption off.
6. WHEN the Headline dimension is applied, THE Style_Applier SHALL switch the key-point captions on for a reference with headline-style text after the first 3 seconds and off for any other reference.
7. IF the project has no Hook_Caption when the Headline dimension is applied to a reference with a Headline, THEN THE Style_Summary SHALL show Headline as Partly_Matched with the reason (AI pass not run, failed, offline or no hook found).

### Requirement 8: Pictures

**User Story:** As a creator, I want pictures over my talk as often as in the reference and in the same layout, so that my video has the same visual variety.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL measure the Reference_Video's Picture_Rate.
2. THE Style_Analyzer SHALL measure the median time a picture stays on screen in the Reference_Video.
3. THE Style_Analyzer SHALL classify each picture as full screen or card (covering part of the frame while the speaker stays visible) and record the more frequent layout.
4. WHEN the Pictures dimension is applied to a reference with a Picture_Rate above zero, THE Style_Applier SHALL switch pictures on and switch on the number of suggested picture moments nearest to the Picture_Rate times the Styled_Edit's length in minutes.
5. WHEN the Pictures dimension is applied, THE Style_Applier SHALL choose the picture moments that give the longest shortest gap between two switched-on moments.
6. WHEN the Pictures dimension is applied, THE Style_Applier SHALL set the layout of the switched-on picture moments to the Reference_Video's more frequent layout.
7. WHEN the Pictures dimension is applied, THE Style_Applier SHALL set each picture's time on screen to the Reference_Video's median, limited to 2.5 to 3.5 seconds for full screen and 3 to 5 seconds for card.
8. WHEN the Pictures dimension is applied to a reference with a Picture_Rate of zero, THE Style_Applier SHALL switch pictures off.
9. IF the project has fewer suggested picture moments than the Picture_Rate needs, THEN THE Style_Summary SHALL show Pictures as Partly_Matched with the reference's and the applied pictures per minute.

### Requirement 9: Music

**User Story:** As a creator, I want background music at the reference's level and ducking, using my own track, so that my video sounds like the reference without using the reference's music.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL detect whether the Reference_Video has background music.
2. THE Style_Analyzer SHALL measure the Reference_Video's music level relative to the speech level, in decibels.
3. THE Style_Analyzer SHALL classify the Reference_Video's music as Ducked (quieter while someone speaks) or Steady, and measure the ducking depth in decibels for Ducked music.
4. WHEN the Music dimension is applied to a reference with music, THE Style_Applier SHALL switch music on and set the music volume so that the Styled_Edit's music level relative to speech is within 4 dB of the reference's.
5. WHEN the Music dimension is applied to Ducked music, THE Style_Applier SHALL set the ducking depth to the measured depth, limited to 3 to 30 dB.
6. WHEN the Music dimension is applied to Steady music, THE Style_Applier SHALL set the ducking depth to 0 dB.
7. WHEN the Music dimension is applied to a reference without music, THE Style_Applier SHALL switch music off.
8. IF the project has no music track when the Music dimension is applied to a reference with music, THEN THE Style_Summary SHALL show Music as Partly_Matched and offer to choose a track from the phone.

### Requirement 10: Colour look

**User Story:** As a creator, I want my video's brightness and colours to move toward the reference's look, so that the edit feels similar without making skin look wrong.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL measure the Look_Measures of the Reference_Video.
2. WHEN the Colour_Look dimension is applied, THE Style_Applier SHALL choose, for each Raw_Clip, the light preset, the light strength and a warmth, contrast and saturation adjustment.
3. FOR ALL Raw_Clips and Style_Profiles, each Look_Measure of each Raw_Clip in the Styled_Edit SHALL be at least as close to the Reference_Video's Look_Measure as before the Colour_Look dimension was applied (metamorphic property).
4. THE Style_Applier SHALL limit each Raw_Clip's adjustment to brightness ±0.15, contrast ±25%, saturation ±30% and warmth ±0.10.
5. IF a Look_Measure of the Styled_Edit differs from the Reference_Video's by more than the tolerance in Requirement 23 after the Colour_Look dimension is applied, THEN THE Style_Summary SHALL show Colour_Look as Partly_Matched with the reason that a larger change would distort skin tones.

### Requirement 11: Format

**User Story:** As a creator, I want the same shape of video as the reference and to see how my edit's length compares, so that the result fits where I post.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL measure the Reference_Video's duration in seconds.
2. THE Style_Analyzer SHALL classify the Reference_Video's shape as Vertical (9:16), Portrait (4:5), Square (1:1), Landscape (16:9) or Other.
3. WHEN the Format dimension is applied to a Vertical reference, THE Style_Applier SHALL keep the project's vertical format, or set the Instagram Reel format when the project uses the Video format.
4. WHEN the Format dimension is applied to a Landscape or Square reference whose shape matches the first video clip's shape, THE Style_Applier SHALL set the Video format.
5. IF the project cannot produce the Reference_Video's shape, THEN THE Style_Summary SHALL show Format as Partly_Matched with both shapes and keep the project's format.
6. THE Style_Summary SHALL show the Reference_Video's duration next to the Styled_Edit's duration.
7. WHILE the Structure dimension is off, IF the Styled_Edit is more than 25% longer than the Reference_Video, THEN THE Style_Summary SHALL name the switches that shorten the edit (Structure, Pace, retakes, off-topic asides).
8. WHILE the Structure dimension is off, THE Style_Applier SHALL leave the filler, retake and off-topic cut switches as the user set them.

### Requirement 12: Transitions

**User Story:** As a creator, I want my edit to use the same kinds of transitions between shots as the reference, so that my video feels cut the same way.

#### Acceptance Criteria

1. THE Style_Analyzer SHALL classify each Shot_Boundary of the Reference_Video as a Hard_Cut or as one of the five Transition_Kinds.
2. THE Style_Analyzer SHALL measure the Transition_Rate of each Transition_Kind.
3. THE Style_Analyzer SHALL measure the median Transition_Duration of each Transition_Kind, in seconds.
4. WHEN the Transitions dimension is applied to a reference with a Transition_Rate above zero for any Transition_Kind, THE Style_Applier SHALL assign Transition_Kinds to the Styled_Edit's segment joins and Framing_Changes so that each Transition_Kind's share of those Shot_Boundaries is within 0.15 of the Reference_Video's Transition_Rate.
5. THE Style_Applier SHALL spread the assigned Transition_Kinds over the Styled_Edit in a fixed order, so that the same Style_Profile and Raw_Clips always give the same Render_Plan.
6. WHEN the Transitions dimension is applied, THE Style_Applier SHALL set each Transition_Duration to the median of its Transition_Kind, limited to 0.1 to 0.6 seconds.
7. THE Style_Applier SHALL centre each transition on its Shot_Boundary, so that the transition covers the last half of its Transition_Duration of the outgoing Shot and the first half of the incoming Shot.
8. THE Style_Applier SHALL limit each Transition_Duration to the length of the shorter of the two Shots at its Shot_Boundary.
9. THE Style_Applier SHALL draw each transition only from frames that the Styled_Edit already shows around the Shot_Boundary.
10. FOR ALL Styled_Edits, switching the Transitions dimension on or off SHALL leave the Styled_Edit's duration, the audio and the position of every spoken word unchanged (invariant).
11. WHERE a transition sits at a Framing_Change, THE Style_Applier SHALL blend the wide and the close framing of the same moment.
12. THE Render_Plan SHALL hold the kind, the Shot_Boundary time and the Transition_Duration of each transition.
13. THE Editor's preview and the export SHALL draw each transition from the same Render_Plan values.
14. FOR ALL transitions of a Styled_Edit, the frame at the middle of the transition in the export SHALL differ from the same frame in the preview by at most 5% mean pixel difference.
15. WHEN the Transitions dimension is applied to a reference with every Shot_Boundary a Hard_Cut, THE Style_Applier SHALL switch transitions off.
16. THE Editor SHALL show each transition as a per-item switch at its Shot_Boundary and offer a control for the Transition_Duration.
17. IF the Styled_Edit has fewer Shot_Boundaries than the Transition_Rate needs, THEN THE Style_Summary SHALL show Transitions as Partly_Matched with the reference's and the applied share of each Transition_Kind.
18. IF the Style_Analyzer finds a transition that is not one of the five Transition_Kinds, THEN THE Style_Profile SHALL include a Not_Matched_Item for it (see Requirement 14).

### Requirement 13: Structure

**User Story:** As a creator, I want my edit to open with my strongest line and come close to the reference's length, so that my video is built like the reference.

#### Acceptance Criteria

1. WHEN the Structure dimension is applied to a project with a Hook_Line, THE Style_Applier SHALL move the Hook_Line to the start of the Styled_Edit.
2. THE Style_Applier SHALL move the Hook_Line's subtitles, captions, pictures and music ducking together with the Hook_Line.
3. FOR ALL Styled_Edits, moving the Hook_Line SHALL leave the Styled_Edit's duration unchanged (invariant).
4. WHEN the Structure dimension is applied to an edit longer than 1.15 times the Reference_Video's duration, THE Style_Applier SHALL switch on the retake and off-topic cuts.
5. WHEN the Structure dimension is applied and the edit remains longer than 1.15 times the Reference_Video's duration, THE Style_Applier SHALL add Length_Trims in order of lowest Line_Priorities first until the edit is at most 1.15 times the Reference_Video's duration.
6. THE Style_Applier SHALL make each Length_Trim remove whole Transcript_Lines only.
7. THE Style_Applier SHALL keep the Hook_Line out of every Length_Trim.
8. THE Style_Applier SHALL stop adding Length_Trims when the Length_Trims together remove 60% of the speech that the edit kept before the Length_Trims.
9. IF the Styled_Edit is more than 15% longer than the Reference_Video after the Length_Trims, THEN THE Style_Summary SHALL show Structure as Partly_Matched with both durations.
10. IF the Styled_Edit is more than 15% shorter than the Reference_Video, THEN THE Style_Summary SHALL show Structure as Partly_Matched with both durations and the reason that StoryForge adds no content.
11. THE Editor SHALL show the Hook_Line move as a switch, and each Length_Trim as a per-item switch with the trimmed words.
12. IF the project has no Hook_Line, THEN THE Style_Summary SHALL show the opening of Structure as Partly_Matched with the reason.
13. IF the Line_Priorities are missing, THEN THE Style_Summary SHALL show the length of Structure as Partly_Matched with the reason (AI pass not run, failed, offline, daily limit reached, server busy or AI unavailable).
14. THE Style_Summary SHALL state that the opening follows the short-video habit of starting with the strongest line, because StoryForge does not read the Reference_Video's speech.

### Requirement 14: What could not be matched

**User Story:** As a creator, I want to see what in the reference StoryForge cannot reproduce, so that I know the result's limits and nothing is dropped silently.

#### Acceptance Criteria

1. WHEN the Style_Analyzer detects a transition that is not one of the five Transition_Kinds (for example a shape wipe, glitch, spin, 3D or light-leak transition), THE Style_Profile SHALL include a Not_Matched_Item for other transitions with the number found.
2. WHEN the Style_Analyzer detects moving or animated text or graphics, THE Style_Profile SHALL include a Not_Matched_Item for animated text and graphics.
3. WHEN the Reference_Video has Reference_Subtitles or a Headline, THE Style_Profile SHALL include a Not_Matched_Item stating that StoryForge uses its nearest bundled font family and not the reference's exact font.
4. WHEN the Style_Analyzer detects moving footage without the speaker, THE Style_Profile SHALL include a Not_Matched_Item stating that StoryForge suggests pictures in place of that footage.
5. WHEN the Style_Analyzer detects a camera move within a Shot, THE Style_Profile SHALL include a Not_Matched_Item for camera moves.
6. WHEN the Style_Analyzer detects a split screen or a change of camera angle, THE Style_Profile SHALL include a Not_Matched_Item for the layout or the camera angles.
7. WHEN the Style_Analyzer detects short sound effects at Shot_Boundaries, THE Style_Profile SHALL include a Not_Matched_Item for sound effects.
8. THE Style_Summary SHALL list every Not_Matched_Item of the Style_Profile, each with a Plain_Language_Line reason.
9. THE Style_Summary SHALL list every Not_Measured value and every Partly_Matched Style_Dimension with the reason.
10. THE Style_Summary SHALL show a fixed note naming the effects StoryForge cannot add: other kinds of transitions, animated text and graphics, stickers, other fonts, speed changes, sound effects and camera moves within a shot.
11. THE Style_Summary SHALL state that StoryForge copies the style and structure only and uses no footage, music or words from the Reference_Video.

### Requirement 15: Apply the style as a normal edit

**User Story:** As a creator, I want the matched style to become a normal StoryForge edit, so that preview, timeline, export and every control work as before.

#### Acceptance Criteria

1. THE Style_Applier SHALL express the Styled_Edit only as Edit_Settings values, per-item switches and the project's output format.
2. THE Editor SHALL preview, show and export the Styled_Edit from one Render_Plan, as for an Automatic_Edit.
3. WHEN the user taps Apply in the Style_Summary, THE Style_Applier SHALL apply every switched-on Style_Dimension as one undo step.
4. WHEN the user taps Apply, THE Editor SHALL show the Styled_Edit in the preview within 1 second on the Reference_Low_End_Phone.
5. THE Style_Applier SHALL keep every per-item switch the user set by hand before the Style_Profile was applied.
6. THE Style_Applier SHALL leave the settings of a Not_Measured Style_Dimension unchanged.
7. WHILE a Style_Profile is applied, THE Editor SHALL keep every existing control and per-item switch working as for an Automatic_Edit.
8. THE Editor SHALL offer a control for each value the Style_Applier sets that has no control today: punch-in strength, music ducking depth, colour adjustment strength, and the mix and duration of transitions.
9. WHEN new clip analysis results, editorial AI results or Line_Priorities arrive for a project with an applied Style_Profile, THE Style_Applier SHALL apply the Style_Profile to the new suggestions without adding an undo step.
10. WHEN the user reopens a project with an applied Style_Profile, THE Editor SHALL show the same Styled_Edit and Style_Summary as when the project was closed.
11. IF the Raw_Clips have no clip analysis results, THEN THE Style_Summary SHALL show Pacing, Transitions, Subtitle_Look, Headline, Pictures and Structure as waiting for the clip analysis, with an action that starts the clip analysis.

### Requirement 16: Summary and dimension switches

**User Story:** As a creator, I want a short plain summary of what was matched with a switch per dimension, so that I stay in control of the result.

#### Acceptance Criteria

1. WHEN the analysis finishes, THE Style_Summary SHALL show one Plain_Language_Line per Style_Dimension with the Dimension_Status, the reference's value and the value StoryForge will set.
2. THE Style_Summary SHALL show a switch for each Style_Dimension.
3. WHEN a Style_Profile is first shown, THE Style_Summary SHALL show every measured Style_Dimension switched on and every Not_Measured Style_Dimension switched off and disabled.
4. WHILE a Style_Profile is applied, THE Editor SHALL open the Style_Summary with one tap from the editor screen.
5. WHEN the user switches a Style_Dimension off after applying, THE Style_Applier SHALL restore the switched-off Style_Dimension's settings to the Pre_Style_Settings values as one undo step.
6. WHEN the user switches a Style_Dimension on after applying, THE Style_Applier SHALL set the switched-on Style_Dimension's settings from the Style_Profile as one undo step.
7. WHEN the user changes a Style_Dimension switch, THE Editor SHALL update the preview within 1 second on the Reference_Low_End_Phone.
8. THE Style_Summary SHALL show numbers in seconds, counts per minute, percentages or decibels, and colours as colour swatches.
9. WHILE any target of Requirement 25 is unmet, THE Style_Summary SHALL show the Beta label.

### Requirement 17: Remove or replace the style

**User Story:** As a creator, I want to undo the style or go back to the edit I had before at any time, so that trying a reference carries no risk.

#### Acceptance Criteria

1. WHEN the user taps Undo right after applying a Style_Profile, THE Editor SHALL restore the Pre_Style_Settings.
2. WHEN the user chooses "Remove style", THE Style_Applier SHALL restore every setting the Style_Profile changed to the Pre_Style_Settings value, as one undo step.
3. WHEN the user chooses "Remove style", THE Style_Applier SHALL keep the changes the user made after applying to settings the Style_Profile did not change.
4. WHEN the user applies a Style_Profile to a project that already has an applied Style_Profile, THE Style_Applier SHALL replace the earlier Style_Profile, starting from the earlier Style_Profile's Pre_Style_Settings.
5. FOR ALL Edit_Settings and Style_Profiles, applying a Style_Profile and then removing the Style_Profile with no change in between SHALL give back the original Edit_Settings (round-trip property).
6. FOR ALL Edit_Settings and Style_Profiles, applying the same Style_Profile twice SHALL give the same Edit_Settings as applying the Style_Profile once (idempotence).
7. FOR ALL applied Style_Profiles, switching a Style_Dimension off and on again SHALL give back the same Edit_Settings (round-trip property).

### Requirement 18: Saved styles

**User Story:** As a creator, I want to save a matched style by name and reuse it, so that my next videos get the same style without a reference video.

#### Acceptance Criteria

1. WHEN the user chooses "Save style" in the Style_Summary, THE StoryForge_App SHALL save the Style_Profile as a Saved_Style under a user-given name of 1 to 40 characters.
2. THE StoryForge_App SHALL keep Saved_Styles only on the phone.
3. WHEN the user chooses "Match a reference", THE StoryForge_App SHALL list the Saved_Styles, newest first, next to the option to pick a new Reference_Video.
4. WHEN the user picks a Saved_Style, THE Style_Summary SHALL show the Saved_Style's dimensions for the current project without any Reference_Video.
5. THE StoryForge_App SHALL let the user rename and delete each Saved_Style.
6. IF the user saves a Saved_Style while 50 Saved_Styles exist, THEN THE StoryForge_App SHALL ask the user to delete a Saved_Style first.
7. WHEN the user chooses to remove this phone's projects at sign-out, THE StoryForge_App SHALL delete every Saved_Style.

### Requirement 19: Progress, cancel, retry and offline use

**User Story:** As a creator, I want to see the analysis progress, cancel or retry, and use the feature without internet, so that I am never stuck waiting.

#### Acceptance Criteria

1. WHILE the Style_Analyzer runs, THE StoryForge_App SHALL show the current stage in plain words and a percentage, updated at least once per second.
2. WHEN the user taps Cancel during the analysis, THE Style_Analyzer SHALL stop within 2 seconds and leave the project unchanged.
3. IF the analysis fails, THEN THE StoryForge_App SHALL show a Problem_Message with the reason and a "Try again" action.
4. WHEN the user taps "Try again", THE Style_Analyzer SHALL analyse the same Reference_Video again from the start.
5. THE Style_Analyzer SHALL measure the Reference_Video without a network connection.
6. THE Style_Applier SHALL apply a Style_Profile without a network connection.
7. WHILE the phone is offline, IF picture files, the Hook_Caption or the Line_Priorities are missing, THEN THE Style_Summary SHALL show the Pictures, Headline or Structure dimension as waiting for a connection.
8. WHEN the user leaves the analysis screen during the analysis, THE StoryForge_App SHALL continue the analysis and show the result when the user returns.
9. IF the StoryForge_App is closed during the analysis, THEN THE StoryForge_App SHALL show the analysis as stopped, with a "Try again" action, the next time the project opens.
10. IF the user starts an analysis while an export is running, THEN THE StoryForge_App SHALL start the analysis after the export finishes and show that the analysis is waiting.
11. THE StoryForge_App SHALL run at most one style analysis at a time.

### Requirement 20: Limits on phones and cost

**User Story:** As a creator with any supported phone, I want the analysis to finish in a predictable time without crashing, draining the battery or overheating the phone, and as the owner, I want the cloud cost bounded, so that the feature works for everyone.

#### Acceptance Criteria

1. WHILE running on the Reference_Main_Phone, THE Style_Analyzer SHALL finish the analysis of a 60-second Reference_Video within 45 seconds and of a 180-second Reference_Video within 135 seconds.
2. WHILE running on the Reference_Low_End_Phone, THE Style_Analyzer SHALL finish the analysis of a 60-second Reference_Video within 90 seconds and of a 180-second Reference_Video within 270 seconds.
3. WHILE running on the Reference_Low_End_Phone, THE Style_Analyzer SHALL use at most 150 MB of memory above the StoryForge_App's use before the analysis started.
4. THE Style_Analyzer SHALL use at most 50 MB of temporary storage.
5. IF the phone has less than 100 MB of free storage, THEN THE StoryForge_App SHALL show a Problem_Message with the space needed and start no analysis.
6. WHILE the Style_Analyzer runs on the Reference_Low_End_Phone, THE StoryForge_App SHALL draw the screen at 30 frames per second or more.
7. IF the analysis runs out of memory, THEN THE Style_Analyzer SHALL stop, show a Problem_Message and leave the project unchanged.
8. WHILE the Style_Analyzer runs on the Reference_Main_Phone or the Reference_Low_End_Phone, starting at a battery charge of at least 50%, THE Style_Analyzer SHALL use at most 3% of the full battery charge for a 60-second Reference_Video and at most 8% for a 180-second Reference_Video.
9. IF the phone reports a severe heat level during the analysis, THEN THE Style_Analyzer SHALL stop, show a Problem_Message that the phone is too warm and offer "Try again" after the phone has cooled, leaving the project unchanged.
10. IF the battery charge is below 15% and the phone is not charging when the user starts an analysis, THEN THE StoryForge_App SHALL show a Problem_Message that the analysis uses battery and let the user continue or cancel.
11. THE Style_Analyzer SHALL measure a Reference_Video without calling the StoryForge_Server or any paid provider.
12. THE StoryForge_App SHALL save, list and apply Saved_Styles without calling the StoryForge_Server.
13. THE StoryForge_Server SHALL compute Line_Priorities only from the transcripts of the project's finished clip analyses.
14. THE StoryForge_App SHALL request Line_Priorities at most once per set of clip analyses of a project and reuse the Line_Priorities for every Style_Profile applied to the project.
15. THE StoryForge_Server SHALL count each Line_Priorities request against the per-user daily limit in Requirement 21 and against the daily spend cap.
16. IF the day's spending on AI edits reaches the daily spend cap set in the StoryForge_Server configuration, THEN THE StoryForge_Server SHALL refuse new Line_Priorities requests until 00:00 UTC with a message that the StoryForge_App shows as the Structure dimension's reason.
17. THE StoryForge_Server SHALL give every Transcript_Line of the request exactly one Line_Priority and accept only line numbers that exist in the transcript.
18. IF the AI provider fails while computing Line_Priorities, THEN THE StoryForge_Server SHALL report the failure with a flag that says whether a retry can succeed.
19. IF the StoryForge_Server reports a Line_Priorities failure that a retry can fix, THEN THE Style_Summary SHALL offer "Try again" for the Structure dimension.
20. THE StoryForge_Server SHALL bill the AI provider through the owner's own Gemini key, with the daily spend cap set by the owner before the testers start.

### Requirement 21: Capacity for 100 users and 3 matches a day

**User Story:** As the owner, I want 100 testers to run up to 3 reference matches each per day without slow answers or failures, so that the first release works for everyone at once.

#### Acceptance Criteria

1. THE StoryForge_Server SHALL serve 100 active users who each run up to 3 reference matches per UTC day, which is 300 matches a day.
2. THE StoryForge_Server SHALL allow each user at least 3 Line_Priorities requests per UTC day, set to 5 for the first release, counted apart from the user's other AI edit requests.
3. IF a user has used the daily limit of Line_Priorities requests, THEN THE StoryForge_Server SHALL refuse the next request with the limit and the reset time (00:00 UTC), and THE Style_Summary SHALL show both as the Structure dimension's reason.
4. THE Load_Test_Harness SHALL send 300 Line_Priorities requests from 100 distinct test users over one simulated day, including a burst of 30 requests within 60 seconds, to a StoryForge_Server of the production size (one 2 GB instance running the API and the Celery workers).
5. THE Load_Test_Harness SHALL use the real Gemini provider for at least 30 of the requests and a stand-in provider with the Gemini waiting times measured in those requests for the others.
6. WHEN the Load_Test_Harness runs, THE StoryForge_Server SHALL answer at least 95% of the Line_Priorities requests within 60 seconds and every request within 120 seconds or with a failure flag that says a retry can succeed.
7. WHEN the Load_Test_Harness runs, THE StoryForge_Server SHALL lose no request and SHALL keep its memory use at or below 1.6 GB.
8. WHEN the Load_Test_Harness runs, THE StoryForge_Server SHALL answer its health check within 1 second throughout the test.
9. IF the queue of Line_Priorities requests would make a request wait longer than 60 seconds, THEN THE StoryForge_Server SHALL answer with a "busy, try again in N seconds" flag, and THE Style_Summary SHALL show the Structure dimension as waiting with that time.
10. THE StoryForge_Server SHALL record each day's number of Line_Priorities requests, refused requests, waiting times and spending, so that the owner can check the targets in this requirement.
11. WHEN the Load_Test_Harness has run, THE Load_Test_Harness SHALL record the results, the date and the server size in docs/AI_EVALUATION.md.

### Requirement 22: Existing features keep working, and stored formats

**User Story:** As a creator, I want my existing projects and edits to behave exactly as before, and as a developer, I want the new data stored in versioned formats that read back exactly, so that nothing breaks across app updates.

#### Acceptance Criteria

1. THE StoryForge_App SHALL build, for a project without an applied Style_Profile, the same Render_Plan as the version before this feature for the same clips, analysis results and Edit_Settings.
2. WHEN the StoryForge_App loads Edit_Settings saved by the version before this feature, THE StoryForge_App SHALL keep every saved value and give each new value the setting that reproduces the earlier behaviour (hard cuts with no transitions, 1.12 zoom on every other segment, 18 dB ducking, no colour adjustment, no Hook_Line move, no Length_Trims).
3. THE StoryForge_App SHALL pass every existing automated test of the app and the backend with the feature in place.
4. WHEN a Styled_Edit is exported, THE StoryForge_App SHALL produce an MP4 that passes the existing export checks: video and audio streams present, the Render_Plan's duration within 0.1 seconds, and the expected dimensions and orientation.
5. THE StoryForge_App SHALL send, for a project without an applied Style_Profile, the same clip analysis, editorial AI and dubbing requests as the version before this feature.
6. THE Style_Profile_Printer SHALL write a Style_Profile as JSON with a schema version and keys in a fixed order.
7. WHEN given valid Style_Profile JSON, THE Style_Profile_Parser SHALL build the equal Style_Profile.
8. IF Style_Profile JSON is invalid or holds a value outside the supported range, THEN THE Style_Profile_Parser SHALL return an error naming the field.
9. WHEN Style_Profile JSON has an older schema version, THE Style_Profile_Parser SHALL read the JSON and give each value added later the Not_Measured status.
10. IF Style_Profile JSON has a newer schema version than the StoryForge_App knows, THEN THE Style_Profile_Parser SHALL return an error stating that a newer app version made the style.
11. FOR ALL valid Style_Profiles, parsing the JSON written by the Style_Profile_Printer SHALL give a Style_Profile equal to the original (round-trip property).
12. FOR ALL Edit_Settings that use the new values, reading the saved JSON SHALL give Edit_Settings equal to the original (round-trip property).
13. WHEN the StoryForge_App reads a Render_Plan without transitions, THE StoryForge_App SHALL draw every Shot_Boundary as a Hard_Cut.

### Requirement 23: Measurement accuracy on references with known settings

**User Story:** As the owner, I want the measured style checked against videos with known settings, so that the feature's claims rest on evidence.

#### Acceptance Criteria

1. THE Style_Test_Harness SHALL make Synthetic_References that cover every Style_Dimension, both Vertical and Landscape shapes, and speech in English and Hindi.
2. THE Style_Test_Harness SHALL make Synthetic_References for each of the five Transition_Kinds, for a mix of all five, and for Hard_Cuts only.
3. THE Style_Test_Harness SHALL make Synthetic_References for each of the 19 Subtitle_Styles.
4. FOR ALL Synthetic_References, the measured Average_Shot_Length SHALL be within ±20% of the known value.
5. FOR ALL Synthetic_References with speech, the Pace derived from the measured Kept_Pause length SHALL equal the known Pace.
6. FOR ALL Synthetic_References with a speaker, the measured Punch_In_Rate SHALL be within ±0.15 and the Punch_In_Strength within ±0.05 of the known values.
7. FOR ALL Synthetic_References with a speaker, the framing class SHALL equal the known class and the face centre SHALL be within 0.05 of the known position.
8. FOR ALL Synthetic_References with subtitles, each measured Subtitle_Feature (Uppercase, box, outline, highlight mode, words shown at once, word-by-word reveal) SHALL equal the known value, and the chosen Subtitle_Style SHALL be the known Subtitle_Style or another Subtitle_Style with the same measurable Subtitle_Features.
9. FOR ALL Synthetic_References with subtitles, the subtitle centre SHALL be within 0.05, the text height within ±15%, and each colour channel of the three Subtitle_Colour_Slots within 30 of 255 of the known values.
10. FOR ALL Synthetic_References, Headline presence SHALL equal the known value and the Headline duration SHALL be within ±0.5 seconds.
11. FOR ALL Synthetic_References, the Picture_Rate SHALL be within ±1 picture per minute and the layout SHALL equal the known layout.
12. FOR ALL Synthetic_References with sound, music presence and the Ducked or Steady class SHALL equal the known values, and the music level relative to speech SHALL be within ±4 dB.
13. FOR ALL Synthetic_References, brightness SHALL be within ±0.05, contrast and saturation within ±15%, and warmth within ±0.03 of the known values.
14. FOR ALL Synthetic_References, the shape SHALL equal the known shape and the duration SHALL be within ±0.1 seconds.
15. FOR ALL Synthetic_References with at least 4 Shot_Boundaries, the measured Transition_Kind SHALL equal the known kind for at least 90% of the Shot_Boundaries, and the Style_Analyzer SHALL classify at most 5% of the Hard_Cuts as a transition.
16. FOR ALL Synthetic_References with transitions, each measured Transition_Rate SHALL be within ±0.15 and each median Transition_Duration within ±0.1 seconds of the known values.
17. FOR ALL Synthetic_References that contain a transition of another kind, animated text, a camera move or a sound effect, the Style_Profile SHALL include the matching Not_Matched_Item.

### Requirement 24: The applied edit follows the style

**User Story:** As the owner, I want proof that the applied edit follows the measured style and structure, or says why not, so that "matched" means something.

#### Acceptance Criteria

1. FOR ALL Style_Profiles and Raw_Clips, each switched-on Style_Dimension of the Styled_Edit SHALL be within the tolerances of Requirement 23, measured from the Render_Plan and Edit_Settings, or shown as Partly_Matched with a reason ("match or explain" property).
2. FOR ALL Style_Profiles and Raw_Clips, every subtitle and headline word of the Styled_Edit SHALL come from the Raw_Clips' transcript or the Hook_Caption (invariant).
3. FOR ALL Style_Profiles and Raw_Clips, the Styled_Edit's duration SHALL equal the duration of the Automatic_Edit with the same Pace and cut switches, minus the time that only the switched-on Length_Trims remove (invariant).
4. FOR ALL Styled_Edits with the Structure dimension on and a Hook_Line, the Hook_Line SHALL start at output time 0.
5. FOR ALL Styled_Edits, every Length_Trim SHALL start and end at Transcript_Line boundaries and exclude the Hook_Line (invariant).
6. FOR ALL Styled_Edits, the Styled_Edit with transitions SHALL have the same duration, the same audio and the same word timing as the Styled_Edit with every Shot_Boundary a Hard_Cut (invariant).
7. WHEN at least 5 Synthetic_References are applied to at least 2 sets of Raw_Clips and the Styled_Edits are exported, THE Style_Analyzer SHALL measure each export within the tolerances of Requirement 23 for every Style_Dimension shown as Matched.

### Requirement 25: Evaluation on real references with human review

**User Story:** As the owner, I want the feature tested on real videos with human judges before the feature loses the Beta label, so that the app makes no unsupported quality claim.

#### Acceptance Criteria

1. THE Evaluation_Set SHALL consist of at least 20 real reference videos that the owner supplied or approved, including talking-head videos with a range of Subtitle_Styles, with and without music, with and without pictures, with each of the five Transition_Kinds, in Vertical and Landscape shapes, and with English, Hindi and Hinglish speech.
2. WHEN the Style_Analyzer runs on the Evaluation_Set, at least 80% of the measured values SHALL be within the tolerances of Requirement 23 compared with the human labels.
3. WHEN the Style_Analyzer runs on the Evaluation_Set, the chosen Subtitle_Style SHALL equal the human label, or another Subtitle_Style with the same measurable Subtitle_Features, for at least 80% of the videos with subtitles.
4. WHEN the Style_Analyzer runs on the Evaluation_Set, the measured Transition_Kind SHALL equal the human label for at least 80% of the labelled transitions.
5. WHEN at least 3 reviewers compare each Styled_Edit with the Automatic_Edit of the same Raw_Clips, the reviewers SHALL judge the Styled_Edit closer to the Reference_Video in at least 75% of the comparisons.
6. WHEN reviewers list the elements of each Evaluation_Set video that the Styled_Edit lacks, the Style_Summary SHALL show at least 80% of those elements as Not_Matched_Items, Partly_Matched dimensions or the fixed note.
7. WHEN reviewers watch each Styled_Edit that has Length_Trims, the reviewers SHALL judge at least 80% of those edits as making sense without the trimmed lines.
8. WHEN the evaluation runs, THE Style_Test_Harness SHALL record the results, the date, the phones used and the app version in docs/AI_EVALUATION.md.

### Requirement 26: Release readiness and the Beta label

**User Story:** As the owner, I want clear rules for when the feature goes to the 100 testers and when the Beta label comes off, so that the release depends on evidence.

#### Acceptance Criteria

1. WHEN every existing and new automated test passes, every Synthetic_Reference accuracy test of Requirement 23 (including transitions) passes, the timing, memory and battery targets of Requirement 20 are met on the Reference_Main_Phone and the Reference_Low_End_Phone, and the load test of Requirement 21 passes, THE Release_Gate SHALL allow the build to go to the 100 testers with the Beta label.
2. IF any check named in criterion 1 fails, THEN THE Release_Gate SHALL block the build from going to the testers.
3. WHILE any target in Requirement 25 is unmet, THE StoryForge_App SHALL label the "Match a reference" action as Beta.
4. WHEN every target in Requirement 25 is met, THE Release_Gate SHALL allow the Beta label to be removed.
5. THE Release_Gate SHALL keep the Beta label until the human evaluation of Requirement 25 has passed.
6. IF the owner has not yet supplied or approved the 20 reference videos of the Evaluation_Set, THEN THE Release_Gate SHALL keep the Beta label and record the evaluation as not run.
7. THE Release_Gate SHALL record each decision, its date, the app version and the results it relied on in docs/AI_EVALUATION.md.
