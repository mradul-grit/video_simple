# Requirements Document

## Introduction

The Community is a shared space in StoryForge where signed-in users post short messages, with up to 4 pictures, that every other signed-in user can read. People post to suggest improvements to the app, ask questions, show what they made, or talk about making videos. Members comment on posts and upvote them, so the suggestions most people want rise to the top. Users can report posts, comments and members, and block members. The StoryForge team moderates the Community from the app, marks suggestions as planned, in progress, done or declined, and acts on reports within the times Indian law sets.

Posts are visible to every signed-in user. That makes the Community different from "Report a problem" in Settings, which stays as it is: a private message, optionally with the scrubbed error log, that only the StoryForge team reads. Both screens say which is which.

The Community is the first user content that the StoryForge_Server keeps until the user deletes it. Today the server keeps accounts, jobs, AI results for a few days, and usage. Video still stays on the phone: posts carry text and still pictures only.

### Scope

In scope:

- A Community destination in the bottom navigation, with a count of unread Activity_Items.
- Joining: accepting the Community_Rules, confirming an age of 18 or over, and choosing a Community_Name.
- Posts with text, one Category (Suggestion, Question, Showcase or General) and 0 to 4 Pictures, prepared on the phone with location and camera data removed and checked again on the server.
- Sending with progress, cancel and retry, and a Draft kept on the phone.
- Automatic screening of text, names and pictures before other users see them.
- The Feed: Newest and Top orders, category and status filters, My posts, paging, pull to refresh, and an offline copy of the first page.
- Flat comments, upvotes on posts, and Suggestion_Statuses set by the team.
- Editing a post for 24 hours, and deleting one's own posts and comments at any time.
- Reports with reasons and outcomes, and Blocks.
- Moderation_Tools in the app for the StoryForge team, with an Audit_Log.
- Handling of illegal content, court and government orders, and CSAM; a grievance contact and Review_Requests.
- An in-app Activity_List.
- Leaving the community, account deletion, retention periods and purges.
- Rate limits, daily limits, stricter limits for New_Accounts, Flood_Mode and a cap on checking costs.

Out of scope:

- A live group chat, direct messages, @mentions, hashtags and search.
- Video, sound and moving pictures in posts. Video never leaves the phone (docs/ARCHITECTURE_V2.md).
- Photo avatars, and profile pages that list a member's posts.
- Push notifications and email notifications. Push needs new infrastructure (a push service, device tokens and notification consent). The Activity_List and the badge cover the need for now.
- Posts visible to signed-out people or on the web, and sharing posts outside the app.
- Moderation by community members (see decision 2).
- Nested replies, upvotes on comments, emoji reactions, merging duplicate suggestions and a public roadmap page.
- Translating posts.
- iOS (Android first, as for the rest of the app).

### Decisions and assumptions

1. **A forum-style feed** of posts with flat comments and upvotes, not a live chat. A chat needs real-time delivery and is much harder to moderate within the legal deadlines. (Confirmed by the owner.)
2. **Moderators are StoryForge team members only.** An Operator grants the moderator role with a server command. (Confirmed by the owner.)
3. **Only signed-in users see the Community.** The app already requires sign-in for every screen. Only the Community_Rules_Page is public, because the law requires published rules and a grievance contact that anyone can reach. (Confirmed by the owner.)
4. **Screening before publication, failing closed.** Every Post, Comment, Community_Name and Picture is checked before other users see it. Expected volume is small (tens of posts a day), so a wait of up to a minute costs little, while showing an illegal picture even briefly is serious. When a checking service is down, Items wait and then go to a Moderator. Nothing is published unchecked.
5. **Pictures only**, up to 4 per Post and none in Comments. The phone prepares each picture (JPEG, at most 1,600 pixels on the longest side, at most 1 MB, no metadata). The server decodes and re-encodes every upload, so no byte of an uploaded file reaches another phone.
6. **Account deletion deletes community content; it does not anonymise it.** Posts and pictures are the member's personal data: writing, faces and work stay identifiable after the name is removed. Deleting matches the existing rule that account deletion removes all of a user's data. The cost is that other members' comments on the deleted posts go too, and upvote counts drop. The only things kept are the Restricted_Records and Audit_Log entries that the law requires (decision 12).
7. **Pictures are served through short-lived Picture_Links** issued only to signed-in users, following the steering rule "private storage only; short-lived signed URLs". Public links were rejected: a removal must take effect within minutes to meet the 2-hour and 3-hour legal deadlines, and public links can be copied and shared outside the Community. The phone caches pictures by picture id, so a renewed link does not download a picture again.
8. **Notifications stay in the app:** the Activity_List and the badge on the Community destination, refreshed while the app is in use.
9. **Editing:** a Post can be edited for 24 hours after publication (text and Category; Pictures can be removed but not added) while the Suggestion_Status is Open or absent. Later edits could change what people upvoted. Comments can be deleted but not edited. Moderators see earlier versions.
10. **Identity:** each Member chooses a Community_Name, and the name field starts empty. The server's existing users.display_name column is filled from the email (backend/app/api/deps.py takes the part before "@"), so the Community does not use that column. Letter_Avatars replace photo avatars, which would be more pictures to check, often of faces.
11. **Adults only.** Members confirm that they are 18 or older when they join. Under the DPDP Act 2023, processing the data of users under 18 needs verifiable parental consent (DPDP Rules 2025, rule 10, from 13 May 2027). There is no age check beyond this confirmation. The age policy of the rest of the app is outside this spec.
12. **Legal timelines and records.** The table below is the team's reading of the rules. A lawyer must confirm it before launch, as docs/RELEASE_CHECKLIST.md already requires. Meeting the 3-hour deadline is also a staffing commitment: someone must watch the grievance contact at all hours.
13. **CSAM** is reported to the National Cyber Crime Reporting Portal (cybercrime.gov.in) or the police, with the material and its source (POCSO Rules 2020, rule 11). Reporting only to NCMEC in the USA does not meet Indian law. A nudity and sexual-content check on every picture is required. Matching against a list of known CSAM is used where the team gets access to such a service; arranging that access is a launch task.
14. **Duties for significant social media intermediaries** (5 million or more registered users in India), such as asking uploaders to declare AI-made content, do not apply at this size. The 2026 labelling duties for StoryForge's own AI tools (for example AI voice dubbing) are outside this spec and are flagged for legal review.
15. **Moderation_Tools live in the same app**, shown only to Moderators. There is no web console. Restricted_Records (Network_Records, the Evidence_Store and Departed_Member_Records) are reachable only by Operators through logged server commands, not through the app.
16. **Expected volume** at 1,000 monthly users: about 10% post in a month; at most about 30 Posts, 100 Comments and 500 Upvotes a day in the first year; about 600 Pictures a month (about 350 MB a month of stored pictures). The limits in Requirement 25 are about 10 times these figures.
17. **Storage:** post text and other details go in Postgres; Pictures go in private object storage, never in Postgres.
18. **Languages:** posts can be in any language. The Screening_Service is evaluated on English, Hindi and Hinglish before StoryForge relies on it (Requirement 30).
19. **The Community starts switched off** on a new server (Community_Mode Off) until an Operator configures the Grievance_Officer's contact and the Community_Rules_Page address, so the feature cannot go live without its legal basics.
20. Limits, sizes and times in this document are first-version targets. If testing shows a target is wrong, the target changes here first.

#### Legal timelines

| Trigger | Time limit | Source |
|---|---|---|
| Court order, or a reasoned notice from an authorised government officer | Remove within 3 hours | IT Rules 2021, rule 3(1)(d), as amended in 2026 |
| Complaint about nudity, a sexual act, or impersonation including morphed or fake pictures of a person | Remove or disable access within 2 hours | Rule 3(2)(b), as amended in 2026 |
| Complaint about other content the rules forbid (rule 3(1)(b)) | Act within 36 hours | Rule 3(2), as amended in 2026 |
| Any grievance | Acknowledge within 24 hours; resolve within 7 days | Rule 3(2)(a)(i), as amended in 2026 |
| Telling users the rules, the privacy policy and the consequences of breaking the rules | At least once every 3 months | Rule 3(1)(c), as amended in 2026 |
| Content removed for breaking the rules, and its records | Keep for 180 days | Rule 3(1)(g) |
| Registration details of a user who leaves | Keep for 180 days | Rule 3(1)(h) |
| Logs of processing personal data | Keep for at least 1 year | DPDP Rules 2025, rule 8(3), from 13 May 2027 |
| Appeal against the Grievance_Officer's decision | Within 30 days, to the Grievance Appellate Committee | Rule 3A |
| CSAM | Report to the cyber-crime portal or police, with the source | POCSO Rules 2020, rule 11 |

The 2026 amendment (G.S.R. 120(E), notified 10 February 2026, in force 20 February 2026) is summarised by [S.S. Rana & Co.](https://ssrana.in/articles/government-notifies-information-technology-amendment-rules-2026/) and [iPleaders](https://blog.ipleaders.in/it-rules-2026/). Store rules: [Google Play User Generated Content policy](https://support.google.com/googleplay/android-developer/answer/9876937), [Google Play Child Safety Standards](https://support.google.com/googleplay/android-developer/answer/14747720) (required for apps in the Social category, followed here as good practice), and [Apple App Review Guideline 1.2](https://developer.apple.com/app-store/review/guidelines/). DPDP Rules 2025 rule 8 text: [dpdpa.in](https://www.dpdpa.in/dpdpa_rules_2025/Rule_8.htm). POCSO Rules 2020 reporting duty: [Times of India](https://timesofindia.indiatimes.com/india/zero-tolerance-on-child-porn-govt-notifies-new-pocso-rules/articleshow/74602987.cms). Content was rephrased for compliance with licensing restrictions.

## Glossary

- **StoryForge_App**: the Flutter app and its native Android media engine on the user's phone.
- **StoryForge_Server**: the FastAPI backend and Celery workers, with their database and private file storage.
- **Community**: the shared space in which Members' Posts and Comments are visible to signed-in users.
- **Community_Screen**: the StoryForge_App screen opened from the Community destination in the bottom navigation. It shows the Feed and a menu with the Community_Rules, the Activity_List, blocked members, the Member's Community_Name, Leave the community and, for Moderators, the Moderation_Tools.
- **Feed**: the list of Posts on the Community_Screen.
- **Post_Screen**: the screen that shows one Post with all of the Post's Pictures and Comments.
- **Composer**: the StoryForge_App screen for writing a new Post or editing a Post.
- **Image_Preparer**: the part of the StoryForge_App that turns each picked picture into an Upload_Picture.
- **Screening_Service**: the part of the StoryForge_Server that checks Posts, Comments, Community_Names and Pictures automatically, with rules kept on the server and outside checking services reached through adapters.
- **Moderation_Tools**: the StoryForge_App screens and StoryForge_Server functions that only Moderators can use.
- **Moderation_Queue**: the list in the Moderation_Tools of Held Items, open Reports and open Review_Requests, ordered by Deadline.
- **Audit_Log**: the append-only record of every moderation action, every automatic decision on an Item or Member, and every Operator access to Restricted_Records.
- **Activity_Item**: one in-app notice to one user, such as a new Comment on the user's Post.
- **Activity_List**: the list of the user's Activity_Items on the Community_Screen.
- **Community_Rules**: the Community's rules of conduct and terms of use in plain language, with a version number, in English and Hindi.
- **Community_Rules_Page**: a public web page, readable without signing in, that shows the Community_Rules, the child safety standards, and the Grievance_Officer's name and contact details.
- **Member**: a signed-in user who has accepted the current Community_Rules, confirmed being 18 or older, and chosen a Community_Name.
- **Moderator**: a StoryForge team member whose account has the moderator role on the StoryForge_Server.
- **Operator**: a StoryForge team member with access to the StoryForge_Server's command line.
- **Grievance_Officer**: the StoryForge team member named on the Community_Rules_Page who receives complaints and legal orders, and who is the child safety contact.
- **New_Account**: a StoryForge account created less than 7 days ago.
- **Community_Name**: the public name a Member chooses. Other users see the Community_Name instead of the email.
- **Name_Key**: a Community_Name reduced for comparison: Unicode NFKC normalisation, lower case, look-alike characters replaced by one standard character (for example Cyrillic "о" and the digit "0" by "o"), and spaces and punctuation removed.
- **Reserved_Words**: words kept in the StoryForge_Server configuration that a Member's Community_Name may not use, at least "storyforge", "admin", "moderator", "official", "support", "staff" and "team".
- **Reserved_Match**: a Community_Name whose Name_Key contains "storyforge", or one of whose words (split at spaces and punctuation, look-alike characters replaced) equals another Reserved_Word.
- **Team_Badge**: the "StoryForge team" label shown next to a Moderator's Community_Name.
- **Letter_Avatar**: a circle showing the first letter of the Community_Name, in a colour derived from the Public_Member_Id.
- **Public_Member_Id**: the identifier of a Member in community responses. The Public_Member_Id differs from the account id.
- **Post**: a Member's message in the Community: text, one Category, and 0 to 4 Pictures.
- **Comment**: a text reply to a Post. A Post's Comments form one flat list, oldest first.
- **Item**: a Post or a Comment.
- **Category**: Suggestion, Question, Showcase or General.
- **Suggestion_Status**: the team's status of a Suggestion Post: Open, Planned, In_Progress, Done or Declined.
- **Team_Note**: a Moderator's text of up to 500 characters, shown on a Suggestion Post with the Suggestion_Status.
- **Upvote**: one Member's vote for another Member's Post. A Member has at most one Upvote on a Post.
- **Item_State**: one of Checking (being screened), Published (visible to signed-in users), Held (waiting for a Moderator), Rejected (not published, with a reason), Hidden (taken out of view while a Moderator decides) or Removed (taken down by a Moderator). An Item that the author deletes no longer exists for users.
- **Picture**: an image attached to a Post.
- **Upload_Picture**: the image the Image_Preparer makes from a picked picture: JPEG, at most 1,600 pixels on the longest side, at most 1 MB (1,048,576 bytes), without Picture_Metadata.
- **Feed_Picture**: the copy of a Picture that the StoryForge_Server encodes for the Feed: at most 800 pixels on the longest side and at most 200 KB.
- **Full_Picture**: the copy of a Picture that the StoryForge_Server encodes for full-screen viewing: at most 1,600 pixels on the longest side and at most 1 MB.
- **Picture_Link**: a signed web address that lets the StoryForge_App download one Feed_Picture or Full_Picture for at most 1 hour.
- **Picture_Metadata**: data in an image file other than the pixels: EXIF (including GPS location, camera make and model, serial numbers, dates and the embedded preview picture), XMP, IPTC, maker notes and comments.
- **Draft**: an unsent Post kept on the phone: text, Category and Upload_Pictures.
- **Report**: a user's complaint about an Item or a Member, with one Report_Reason and optional details.
- **Report_Reason**: one of: Spam or scam; Harassment, bullying or hate; Nudity or sexual content; Child safety; Shown without consent, impersonated, or in a fake or edited picture; Violence, threats or dangerous acts; Private information; Copyright; Something else illegal.
- **Urgent_Reason**: the Report_Reasons Child safety; Nudity or sexual content; and Shown without consent, impersonated, or in a fake or edited picture.
- **Deadline**: the time by which a Moderator decides an entry in the Moderation_Queue: 2 hours after a Report with an Urgent_Reason; 36 hours after any other Report or after an Item became Held; 7 days after a Review_Request.
- **Block**: a user's choice to stop seeing a Member's Items and to stop that Member from commenting on the user's Posts.
- **Warning**: a moderation notice to a Member that names the rule broken.
- **Suspension**: a moderation action that stops a Member from posting, commenting, upvoting and changing the Community_Name for 1, 7 or 30 days.
- **Ban**: a moderation action with the same restrictions as a Suspension and no end date.
- **Review_Request**: a Member's request that a Moderator look again at a decision against the Member: a Rejected or Removed Item, a Warning, a Suspension, a Ban or a reset Community_Name.
- **Community_Mode**: Open (normal use), Read_Only (users read; nobody posts, comments or upvotes) or Off (the Community is closed).
- **Flood_Mode**: the state in which more than 60 Posts or more than 300 Comments were sent across the Community in the past hour.
- **CSAM**: child sexual abuse material: any picture or text that sexually exploits or abuses a child.
- **Evidence_Store**: restricted storage, separate from the Community's picture storage, for preserved CSAM and other illegal content.
- **Network_Record**: the network address and port that a Post, Comment or Picture upload came from, with the time.
- **Departed_Member_Record**: for a Member who left the Community or deleted the account: the email, Community_Name, Public_Member_Id, join date, departure date and accepted Community_Rules versions.
- **Restricted_Record**: data kept only for legal purposes: Evidence_Store contents, Network_Records, Departed_Member_Records, and Items kept because of an open Report or a Legal_Hold after the author deleted them.
- **Legal_Hold**: a mark set by a Moderator or an Operator that keeps an Item, a Member's data or a Restricted_Record past the normal retention period until the mark is lifted, for a court order, a government order or a police request.
- **Internal_Health_Page**: the existing /api/v1/health/internal endpoint, which lists problems for the team's alerts.
- **Problem_Message**: an on-screen message that states what is wrong and what the user can do next, including the limit when a limit applies.
- **Reference_Low_End_Phone**: an Android phone with at most 3 GB of RAM, named in the test plan (the same phone as in the reference-style-edit spec).
- **Slow_Network**: a connection simulated in tests at 400 kbit/s download, 150 kbit/s upload and 300 ms round-trip time.
- **Screening_Evaluation_Set**: labelled samples for evaluating the Screening_Service: at least 100 texts each in English, Hindi (Devanagari script) and Hinglish (Latin script), and at least 300 lawful pictures, each with human labels for every check.
- **Community_Test_Suite**: the automated backend and app tests for the Community.
- **Project_Docs**: docs/ENGINEERING.md, docs/RELEASE_CHECKLIST.md, SECURITY_PRIVACY.md, API_CONTRACT.md, .env.example, the OpenAPI description and the migration notes.

## Requirements

### Requirement 1: Community in the app's navigation

**User Story:** As a StoryForge user, I want a Community entry in the app's main menu, so that I can reach the community from anywhere in the app.

#### Acceptance Criteria

1. THE StoryForge_App SHALL show a Community destination in the bottom navigation, between Exports and Settings.
2. WHEN the user taps the Community destination, THE StoryForge_App SHALL open the Community_Screen.
3. WHILE the user has unread Activity_Items, THE StoryForge_App SHALL show the number of unread Activity_Items on the Community destination, shown as "9+" above 9.
4. THE StoryForge_App SHALL keep the Home, Exports and Settings destinations, the order of those destinations and the saved state of those screens as before this feature.
5. WHILE the Community_Mode is Read_Only, THE Community_Screen SHALL show the Feed with a notice that the Community is paused, and hide the New post, Comment and Upvote actions.
6. WHILE the Community_Mode is Off, THE Community_Screen SHALL show only a notice that the Community is closed for now.
7. IF the StoryForge_Server answers that the Community does not exist (an older server version), THEN THE Community_Screen SHALL show a notice that this server has no community.
8. THE StoryForge_Server SHALL keep the Community_Mode Off until an Operator has configured the Grievance_Officer's name and contact details and the Community_Rules_Page address.
9. WHEN a Moderator sets the Community_Mode, THE StoryForge_Server SHALL apply the Community_Mode to every request within 1 minute.

### Requirement 2: Join the community

**User Story:** As a StoryForge user, I want to read the community rules, confirm my age and pick a public name before I take part, so that I know the rules and others see the name I chose instead of my email.

#### Acceptance Criteria

1. THE StoryForge_App SHALL let every signed-in user read the Feed, open Posts, read the Community_Rules, report and block without joining.
2. WHEN a signed-in user who is not a Member chooses New post, Comment or Upvote, THE StoryForge_App SHALL show the join steps: the Community_Rules, the age confirmation and the Community_Name.
3. THE StoryForge_App SHALL offer the Community_Rules in English and in Hindi, and show the language the user picks.
4. THE StoryForge_App SHALL state in the join steps that Posts, Comments, Community_Names and Pictures are checked automatically before other users see them, including by outside checking services, and that Moderators read reported Items.
5. WHEN the user accepts the Community_Rules, confirms being 18 or older and chooses an accepted Community_Name, THE StoryForge_Server SHALL make the user a Member and record the accepted Community_Rules version, the time and the age confirmation.
6. IF the user does not confirm being 18 or older, THEN THE StoryForge_App SHALL explain that the Community is for adults and keep the Feed readable for the user.
7. WHEN a new Community_Rules version is published, THE StoryForge_App SHALL ask each Member to accept the new version before the Member's next Post, Comment or Upvote.
8. THE StoryForge_Server SHALL accept Posts, Comments and Upvotes only from Members who accepted the current Community_Rules version.
9. WHEN 3 months have passed since a Member last received a rules reminder or accepted the Community_Rules, THE StoryForge_Server SHALL add an Activity_Item that reminds the Member of the Community_Rules, the privacy policy and the consequences of breaking the rules.

### Requirement 3: Community names and public identity

**User Story:** As a Member, I want a unique public name that cannot pass for the StoryForge team, with my email kept private, so that people know who wrote what without seeing my contact details.

#### Acceptance Criteria

1. THE StoryForge_App SHALL start the Community_Name field empty, with no suggestion taken from the email or from the account's existing display name.
2. THE StoryForge_Server SHALL accept a Community_Name of 3 to 30 characters made of Latin letters, Devanagari letters and signs, the digits 0 to 9, single spaces, full stops, hyphens and underscores, starting and ending with a letter or digit.
3. IF a Community_Name has the same Name_Key as another Member's Community_Name, THEN THE StoryForge_Server SHALL refuse the Community_Name with a Problem_Message that the name is taken.
4. IF a Member's Community_Name is a Reserved_Match, THEN THE StoryForge_Server SHALL refuse the Community_Name with a Problem_Message that the name could be mistaken for the StoryForge team.
5. IF a Community_Name contains an "@" sign or 7 or more digits, THEN THE StoryForge_Server SHALL refuse the Community_Name with a Problem_Message that names cannot contain email addresses or phone numbers.
6. IF the Screening_Service finds abuse in a Community_Name, THEN THE StoryForge_Server SHALL refuse the Community_Name with a Problem_Message.
7. WHERE the account has the moderator role, THE StoryForge_Server SHALL accept Community_Names that are Reserved_Matches.
8. THE StoryForge_Server SHALL mark an author with the Team_Badge only while the author's account has the moderator role.
9. THE StoryForge_App SHALL show each author as the Community_Name with a Letter_Avatar and, for Moderators, the Team_Badge.
10. THE StoryForge_Server SHALL identify authors in community responses only by Community_Name, Public_Member_Id, Team_Badge and the month the Member joined.
11. FOR ALL community responses to users without the moderator role, the response SHALL contain no email address and no account id (invariant).
12. FOR ALL pairs of accepted Community_Names, including names chosen at the same moment, the Name_Keys SHALL differ (invariant).
13. IF a Member changes the Community_Name less than 30 days after the last change, THEN THE StoryForge_Server SHALL refuse the change with a Problem_Message giving the date of the next allowed change.
14. WHEN a Member changes the Community_Name, THE StoryForge_Server SHALL keep the previous Community_Name unavailable to other Members for 30 days and show the new Community_Name on all of the Member's Items.

### Requirement 4: Write a post

**User Story:** As a Member, I want to write a post in a category, so that I can share a suggestion, ask a question, show my work or start a conversation.

#### Acceptance Criteria

1. WHEN a Member taps New post, THE StoryForge_App SHALL open the Composer.
2. THE Composer SHALL ask for one Category (Suggestion, Question, Showcase or General) and keep the Post action disabled until the Member chooses a Category.
3. THE Composer SHALL accept post text of 3 to 2,000 characters, with line breaks, and show the number of characters left once fewer than 200 remain.
4. FOR ALL texts, including Devanagari, emoji and combined characters, the StoryForge_App and the StoryForge_Server SHALL count the same number of characters (invariant).
5. THE StoryForge_App SHALL show the text of Items as plain text.
6. THE StoryForge_App SHALL make only web addresses that start with http:// or https:// tappable in Items.
7. WHEN the user taps a web address in an Item, THE StoryForge_App SHALL show the full address and open the address in the phone's browser only after the user confirms.
8. THE Composer SHALL send only the text, Category and Pictures that the Member chose, without error logs, device details or the app version.

### Requirement 5: Add pictures on the phone

**User Story:** As a Member, I want to add a few pictures to a post, with my location and camera details removed before upload, so that I can show my work without revealing where I am.

#### Acceptance Criteria

1. THE Composer SHALL let the Member attach 0 to 4 Pictures to a Post, and pictures only.
2. THE Composer SHALL pick pictures through the system photo picker without asking for storage or media permissions.
3. THE Image_Preparer SHALL accept JPEG, PNG, WebP, GIF, HEIC and HEIF files of up to 50 MB and up to 200 megapixels.
4. IF a picked file is in another format, larger than 50 MB or larger than 200 megapixels, THEN THE Composer SHALL show a Problem_Message with the limit and leave the Draft unchanged.
5. IF the Member picks more pictures than the Post has room for, THEN THE Composer SHALL add pictures up to 4 in total and show a Problem_Message with the limit of 4.
6. WHEN the Member adds a picture, THE Image_Preparer SHALL make an Upload_Picture from the picture.
7. THE Image_Preparer SHALL turn each picture upright according to the EXIF orientation before removing the Picture_Metadata.
8. FOR ALL pictures with Picture_Metadata, including GPS location tags, the Upload_Picture SHALL contain no Picture_Metadata and no GPS tag (property).
9. FOR ALL pictures with an EXIF orientation, the Upload_Picture SHALL show the picture upright, with a mean pixel difference of at most 3% from the picked picture turned upright and scaled to the same size (property).
10. THE Image_Preparer SHALL use the first frame of a GIF or an animated WebP.
11. WHEN the Member adds an animated picture, THE Composer SHALL state that the Post will show the first frame as a still picture.
12. WHILE running on the Reference_Low_End_Phone, THE Image_Preparer SHALL prepare a 12-megapixel photo within 3 seconds and a 200-megapixel photo within 10 seconds, using at most 150 MB of memory above the StoryForge_App's use before the preparation.
13. IF the phone has less than 20 MB of free storage, THEN THE Composer SHALL show a Problem_Message with the space needed and add no picture.
14. THE Composer SHALL show each attached picture as a thumbnail with a Remove action.

### Requirement 6: Check pictures on the server

**User Story:** As the owner, I want every picture checked and re-encoded on the server, so that a modified app or a crafted file cannot leak location data or attack other members' phones.

#### Acceptance Criteria

1. THE StoryForge_Server SHALL accept a picture upload only for a Post that the uploading Member is sending, through an upload grant limited to 1 MB and usable once.
2. IF an uploaded file is not a decodable JPEG with the JPEG file signature, THEN THE StoryForge_Server SHALL refuse the file.
3. IF an uploaded picture is larger than 1,600 pixels on the longest side or larger than 1 MB, THEN THE StoryForge_Server SHALL refuse the picture.
4. IF decoding an uploaded picture takes longer than 10 seconds, THEN THE StoryForge_Server SHALL stop decoding and refuse the picture.
5. THE StoryForge_Server SHALL encode a Feed_Picture and a Full_Picture from the decoded pixels of each accepted upload, and serve only those two files.
6. FOR ALL uploaded pictures, including pictures with Picture_Metadata sent by a modified app, the Feed_Picture and the Full_Picture SHALL contain no Picture_Metadata (property).
7. THE StoryForge_Server SHALL keep Pictures in private file storage, and keep only picture details (owner, Post, size, width, height, state and storage key) in the database.
8. THE StoryForge_Server SHALL send the width and height of each Feed_Picture and Full_Picture with the Post.

### Requirement 7: Send a post with progress, cancel, retry and a saved draft

**User Story:** As a Member on a weak connection, I want to see the progress of my post, cancel or retry it, and keep my draft when something fails, so that I never lose what I wrote.

#### Acceptance Criteria

1. WHILE the Composer holds text, a Category or a picture, THE StoryForge_App SHALL keep the Draft on the phone, including after the Composer closes and after the app restarts.
2. THE StoryForge_App SHALL keep at most one Draft.
3. WHEN the Member taps New post while a Draft exists, THE Composer SHALL open the Draft.
4. WHEN the Member confirms Discard, THE StoryForge_App SHALL delete the Draft and the Draft's Upload_Pictures from the phone.
5. WHILE a Post is being sent, THE Composer SHALL show the overall progress as a percentage, updated at least once per second, and the number of Pictures uploaded.
6. WHEN the Member taps Cancel while a Post is being sent, THE StoryForge_App SHALL stop the upload within 2 seconds and keep the Draft.
7. IF sending fails, THEN THE Composer SHALL show a Problem_Message with the reason, keep the Draft and offer Retry.
8. WHEN the Member taps Retry, THE StoryForge_App SHALL upload only the Pictures that the StoryForge_Server has not yet received.
9. FOR ALL sequences of sends, retries, cancels and repeated requests for one Draft, the StoryForge_Server SHALL create at most one Post (idempotence).
10. WHEN the StoryForge_Server accepts the Post, THE StoryForge_App SHALL delete the Draft and show the Post at the top of the Feed with the label "Checking".
11. IF the StoryForge_App is closed while a Post is being sent, THEN THE Composer SHALL open the Draft with Retry the next time the Member taps New post.
12. WHILE the phone is offline, THE Composer SHALL keep the Post action disabled and state that the Draft is saved and can be sent when the phone is online.
13. WHEN the author chooses "Edit and send again" on a Rejected Post within 24 hours of the rejection, THE Composer SHALL open a Draft with the Post's text, Category and Pictures.

### Requirement 8: Automatic screening before publication

**User Story:** As a Member and as the owner, I want posts, comments, names and pictures checked automatically before other users see them, so that spam, abuse and illegal pictures do not reach the community.

#### Acceptance Criteria

1. WHEN a Member sends a Post or a Comment, THE StoryForge_Server SHALL give the Item the Item_State Checking and send the Item to the Screening_Service.
2. THE Screening_Service SHALL check text in English, Hindi and Hinglish for spam, scams, abuse, hate, threats, sexual content, email addresses and phone numbers.
3. THE Screening_Service SHALL check each Picture for nudity, sexual content, violence and gore.
4. WHERE a known-CSAM matching service is configured, THE Screening_Service SHALL compare each Picture with the service's list of known CSAM before any other check.
5. THE Screening_Service SHALL give each Item exactly one result, Pass, Hold or Reject, with the reasons.
6. WHEN the Screening_Service gives Pass, THE StoryForge_Server SHALL make the Item Published.
7. WHEN the Screening_Service gives Hold, THE StoryForge_Server SHALL make the Item Held and add the Item to the Moderation_Queue.
8. WHEN the Screening_Service gives Reject, THE StoryForge_Server SHALL make the Item Rejected and add an Activity_Item for the author with the reason and the Review_Request action.
9. WHEN a Post from a New_Account contains a web address, THE Screening_Service SHALL give Hold.
10. WHEN a Post repeats the text of another Post sent by the same Member in the past 24 hours, THE Screening_Service SHALL give Reject with the reason that the text was already posted.
11. WHEN an Item contains an email address or a phone number, THE Screening_Service SHALL give Reject with the reason that everyone in the Community could see the contact details.
12. THE Screening_Service SHALL give a result within 60 seconds for at least 95% of the Items sent in a day.
13. IF an outside checking service fails or does not answer within 30 seconds, THEN THE Screening_Service SHALL try again up to 3 times with growing waits and keep the Item in Checking.
14. IF an Item has no screening result 30 minutes after the Item was sent, THEN THE StoryForge_Server SHALL make the Item Held and add the Item to the Moderation_Queue.
15. IF no outside checking service is configured for a check, THEN THE Screening_Service SHALL give Hold to every Item that needs that check.
16. IF no outside checking service is configured for a check, THEN THE StoryForge_Server SHALL list the missing service as a problem on the Internal_Health_Page.
17. WHERE the StoryForge_Server runs in development mode, THE Screening_Service SHALL label every result of a test checker as a test result in the Audit_Log and the Moderation_Tools.
18. WHILE an Item is Checking, Held or Rejected, THE StoryForge_App SHALL show the Item to the author with the label "Checking", "Waiting for review" or "Not published" and the reason.

### Requirement 9: Read the feed

**User Story:** As a StoryForge user, I want to scroll through the community's posts, newest or most upvoted first, filter them and refresh, so that I can find ideas, answers and other people's work.

#### Acceptance Criteria

1. THE Feed SHALL show Published Posts in the Newest order by default, ordered by the time each Post was first Published.
2. THE Feed SHALL offer the Top order: most Upvotes first, and newer Posts first among Posts with equal counts.
3. THE Feed SHALL offer the filters All, Suggestions, Questions, Showcase, General and My posts.
4. WHILE the Suggestions filter is on, THE Feed SHALL offer a Suggestion_Status filter with All, Open, Planned, In progress, Done and Declined.
5. WHILE the My posts filter is on, THE Feed SHALL show the Member's own Posts in every Item_State, each with an Item_State label.
6. THE Feed SHALL show for each Post the author's Community_Name, Letter_Avatar and Team_Badge, the Category, the Post's age, the first 300 characters of the text with a More action, the Pictures, the Upvote count, the number of Published Comments, the Suggestion_Status and, for edited Posts, the label "Edited".
7. WHEN the user scrolls to within 5 Posts of the end of the loaded Posts, THE Feed SHALL load the next 20 Posts.
8. FOR ALL sequences of Posts published while a user pages through the Newest order, the pages SHALL contain exactly once every Post that was Published when the first page loaded and is still Published (paging property).
9. THE Feed SHALL show each Post at most once while the user scrolls, in both orders.
10. WHEN the user pulls down at the top of the Feed, THE Feed SHALL reload the first page.
11. WHEN the Community_Screen opens with a loaded first page older than 10 minutes, THE Feed SHALL reload the first page.
12. WHILE the first page is loading, THE Feed SHALL show placeholder rows.
13. WHEN the chosen filter has no Posts, THE Feed SHALL show a message that names the filter and offers New post.
14. WHEN the user taps a Post, THE StoryForge_App SHALL open the Post_Screen with the whole text, all Pictures and the Comments.
15. WHEN the StoryForge_App requests a page of 20 Posts, THE StoryForge_Server SHALL answer within 300 ms for 95% of requests in a load test with 100,000 Posts, 500,000 Comments, 1,000,000 Upvotes and 1,000 Blocks by the requesting user stored.

### Requirement 10: Pictures in the feed

**User Story:** As a user on a slow connection or a low-cost phone, I want pictures to load at a small size, keep their place while loading and come from the phone's cache when I have seen them, so that the feed stays fast and uses little data.

#### Acceptance Criteria

1. THE Feed SHALL load Feed_Pictures.
2. WHEN the user opens a picture, THE StoryForge_App SHALL load the Full_Picture and show the picture full screen with pinch zoom and swiping between the Post's Pictures.
3. WHILE a picture is loading, THE StoryForge_App SHALL show a placeholder with the picture's width-to-height ratio, so that the Feed does not move when the picture appears.
4. IF a picture fails to load, THEN THE StoryForge_App SHALL show a placeholder with a Retry action and keep the rest of the Post readable.
5. THE StoryForge_App SHALL keep downloaded pictures in a cache of at most 100 MB on the phone, removing the least recently shown pictures first, and remove cached pictures older than 7 days.
6. WHEN the StoryForge_App shows a picture that is in the cache, THE StoryForge_App SHALL show the cached copy without downloading the picture again, including after the Picture_Link was renewed.
7. WHEN the StoryForge_Server reports that a cached Post was deleted, Hidden or Removed, THE StoryForge_App SHALL delete the Post's cached text and pictures from the phone.
8. THE StoryForge_App SHALL include the picture cache in the "Temporary files" figure in Settings.
9. WHEN the user taps "Clear temporary files" in Settings, THE StoryForge_App SHALL delete the picture cache.

### Requirement 11: Comments

**User Story:** As a Member, I want to reply to posts and read the replies in order, so that questions get answers and ideas get discussed.

#### Acceptance Criteria

1. THE Post_Screen SHALL show the Post's Published Comments oldest first, 50 at a time, each with the author's Community_Name, Letter_Avatar, Team_Badge and the Comment's age.
2. THE StoryForge_Server SHALL accept Comments of 1 to 1,000 characters of text, without pictures.
3. WHEN a Member sends a Comment, THE Post_Screen SHALL show the Comment at the end of the list with the label "Checking" until the screening result arrives.
4. IF sending a Comment fails, THEN THE Post_Screen SHALL keep the Comment text in the text box and show a Problem_Message with Retry.
5. IF a Post has 500 Comments, THEN THE StoryForge_Server SHALL refuse further Comments on the Post with a Problem_Message that the Post is closed for comments.
6. WHILE a Post is Hidden or Removed, THE StoryForge_Server SHALL refuse new Comments on the Post.

### Requirement 12: Upvotes and top suggestions

**User Story:** As a Member, I want to upvote posts I agree with and see the most upvoted suggestions, so that the StoryForge team knows what the community wants most.

#### Acceptance Criteria

1. THE StoryForge_App SHALL show the Upvote count on every Published Post, and the Upvote action on every Published Post by another Member.
2. WHEN a Member taps Upvote on a Post that has no Upvote from the Member, THE StoryForge_Server SHALL add the Member's Upvote.
3. WHEN a Member taps Upvote on a Post that has the Member's Upvote, THE StoryForge_Server SHALL remove the Member's Upvote.
4. IF the author of a Post sends an Upvote for the Post, THEN THE StoryForge_Server SHALL refuse the Upvote.
5. FOR ALL Posts, the Upvote count SHALL equal the number of Members with an Upvote on the Post (invariant).
6. FOR ALL Members and Posts, adding the same Upvote twice SHALL give the same count as adding the Upvote once (idempotence).
7. FOR ALL Members and Posts, adding and then removing an Upvote SHALL give back the original count (round-trip property).
8. WHEN a Member taps Upvote, THE StoryForge_App SHALL show the new count at once, and restore the previous count with a Problem_Message if the StoryForge_Server refuses the change.
9. THE StoryForge_Server SHALL show who upvoted a Post only to Moderators.
10. WHILE the Feed shows the Top order with the Suggestions filter and the Open status, THE Feed SHALL list open Suggestions with the most Upvotes first.

### Requirement 13: Suggestion status

**User Story:** As a Member who made a suggestion or upvoted one, I want to see what the StoryForge team decided, so that I know whether the change is coming.

#### Acceptance Criteria

1. THE StoryForge_Server SHALL give every new Suggestion Post the Suggestion_Status Open.
2. THE StoryForge_Server SHALL accept Suggestion_Status changes and Team_Notes only from Moderators.
3. WHEN a Moderator sets a Suggestion_Status with an optional Team_Note, THE StoryForge_Server SHALL show the Suggestion_Status and the Team_Note on the Post.
4. WHEN the Suggestion_Status of a Post changes, THE StoryForge_Server SHALL add an Activity_Item for the Post's author and for each Member with an Upvote on the Post.
5. WHEN a Moderator changes the Category of a Post to Suggestion, THE StoryForge_Server SHALL give the Post the Suggestion_Status Open.
6. WHEN a Moderator changes the Category of a Suggestion Post to another Category, THE StoryForge_Server SHALL clear the Post's Suggestion_Status and Team_Note.

### Requirement 14: Edit and delete my own posts and comments

**User Story:** As a Member, I want to fix a mistake in my post soon after posting and delete my posts and comments at any time, so that I stay in control of what I share.

#### Acceptance Criteria

1. WHILE fewer than 24 hours have passed since a Post was first Published and the Post's Suggestion_Status is Open or absent, THE StoryForge_App SHALL offer Edit on the author's Post.
2. WHEN the author edits a Post, THE Composer SHALL allow changes to the text and the Category, and the removal of Pictures.
3. WHEN the author sends an edit, THE StoryForge_Server SHALL screen the new version and keep the previous version visible to other users until the new version passes screening.
4. WHEN an edit passes screening, THE StoryForge_Server SHALL publish the new version and show the label "Edited" on the Post.
5. IF an edit gets Hold or Reject, THEN THE StoryForge_Server SHALL keep the previous version published and add an Activity_Item for the author with the reason.
6. IF an edit arrives more than 24 hours after the Post was first Published, or after a Moderator set a Suggestion_Status other than Open, THEN THE StoryForge_Server SHALL refuse the edit with a Problem_Message that editing has closed.
7. THE StoryForge_Server SHALL keep every previous version of an edited Post for Moderators while the Post exists.
8. THE StoryForge_Server SHALL accept changes to a Comment only as deletion.
9. THE StoryForge_App SHALL offer Delete on each of the author's own Items in every Item_State except Removed.
10. WHEN the author chooses Delete on a Post, THE StoryForge_App SHALL ask for confirmation and state that the Post's Comments are deleted with the Post.
11. WHEN the author deletes a Post, THE StoryForge_Server SHALL take the Post, the Post's Pictures and the Post's Comments out of every user's view within 1 minute.
12. WHEN the author deletes a Comment, THE StoryForge_Server SHALL take the Comment out of every user's view within 1 minute.
13. FOR ALL users and Items written by other users, the StoryForge_Server SHALL refuse edits and deletions of the Item and leave the Item unchanged (permission property).

### Requirement 15: Report a post, a comment or a member

**User Story:** As a user, I want to report a post, comment or member that breaks the rules, with a reason, and hear what happened, so that the community stays safe.

#### Acceptance Criteria

1. THE StoryForge_App SHALL offer Report to every signed-in user on every Published Item and on every Member's name sheet, except the user's own.
2. WHEN the user chooses Report, THE StoryForge_App SHALL ask for one Report_Reason and offer an optional details box of up to 500 characters.
3. IF the Report_Reason is "Something else illegal" and the details have fewer than 10 characters, THEN THE StoryForge_App SHALL ask the user to describe the problem before sending.
4. WHEN the StoryForge_Server receives a Report, THE StoryForge_Server SHALL add the Report to the Moderation_Queue with the Report's Deadline and add an Activity_Item for the reporter confirming that the Report was received.
5. FOR ALL users and Items, reporting the same Item more than once SHALL count as one Report (idempotence).
6. WHEN a Report with an Urgent_Reason is received about an Item, THE StoryForge_Server SHALL make the Item Hidden within 1 minute until a Moderator decides.
7. WHEN a Report with an Urgent_Reason is received, THE StoryForge_Server SHALL list the Report as a problem on the Internal_Health_Page until a Moderator decides.
8. WHEN Reports from 3 different users whose accounts are not New_Accounts are open on a Published Item, THE StoryForge_Server SHALL make the Item Hidden until a Moderator decides.
9. IF Reports from one reporter have already hidden 3 Items on the same day, THEN THE StoryForge_Server SHALL add that reporter's further Reports that day to the Moderation_Queue without hiding the Items.
10. WHEN a Moderator closes a Report, THE StoryForge_Server SHALL add an Activity_Item for the reporter with the outcome: the Item was removed, action was taken on the account, or no rule was broken.
11. THE StoryForge_Server SHALL show the reporter's identity only to Moderators.
12. WHEN the user has sent a Report about a Member or a Member's Item, THE StoryForge_App SHALL offer to Block the Member.

### Requirement 16: Block a member

**User Story:** As a user, I want to block a member, so that I no longer see that member's posts and comments and that member cannot comment on my posts.

#### Acceptance Criteria

1. THE StoryForge_App SHALL offer Block on every Member's name sheet and Item menu, except for the user's own Items and for Moderators.
2. WHEN a user blocks a Member, THE StoryForge_App SHALL remove the blocked Member's Items from the user's screens and from the phone's cache at once.
3. WHILE a user has blocked a Member, THE StoryForge_Server SHALL leave the blocked Member's Items out of every Feed page, Post_Screen and Activity_Item sent to the user.
4. FOR ALL users, Blocks and Items, the responses to a user SHALL contain no Item by a Member whom the user has blocked (property).
5. IF a blocked Member sends a Comment on a Post by the user who blocked the Member, THEN THE StoryForge_Server SHALL refuse the Comment with a Problem_Message that the Member cannot comment on the Post.
6. THE Community_Screen menu SHALL list the user's blocked Members with an Unblock action for each.
7. WHEN the user unblocks a Member, THE StoryForge_Server SHALL include the Member's Published Items in the user's responses again.
8. THE StoryForge_Server SHALL show a user's Blocks only to that user and to Moderators.
9. IF a user who has 1,000 Blocks blocks another Member, THEN THE StoryForge_Server SHALL refuse the Block with a Problem_Message that states the limit.

### Requirement 17: Moderation queue and actions on items

**User Story:** As a Moderator, I want one queue of everything waiting for a decision, ordered by deadline, with quick actions on posts and comments, so that I can meet the legal response times from my phone.

#### Acceptance Criteria

1. WHERE the signed-in account has the moderator role, THE Community_Screen SHALL offer the Moderation_Tools.
2. THE StoryForge_Server SHALL change the moderator role only through an Operator command on the server.
3. FOR ALL moderation requests from accounts without the moderator role, the StoryForge_Server SHALL refuse the request and leave every Item, Member, Report and Review_Request unchanged (permission property).
4. THE Moderation_Queue SHALL list Held Items, open Reports and open Review_Requests, earliest Deadline first, each with the time left before the Deadline.
5. THE Moderation_Queue SHALL show for each entry the Item with all Pictures and earlier versions, the author's Community_Name, Public_Member_Id, account age and earlier moderation actions, the Report_Reasons with counts and details, and the Screening_Service's reasons.
6. THE Moderation_Tools SHALL show each Picture that the Screening_Service flagged, or that was reported with an Urgent_Reason, blurred until the Moderator taps to reveal that Picture.
7. WHEN a Moderator chooses Approve on a Held Item, THE StoryForge_Server SHALL make the Item Published.
8. WHEN a Moderator chooses Hide on a Published Item, THE StoryForge_Server SHALL make the Item Hidden.
9. WHEN a Moderator chooses Remove on an Item, THE StoryForge_Server SHALL make the Item Removed, record the rule broken, and add an Activity_Item for the author with the rule, a link to the Community_Rules_Page and the Review_Request action.
10. WHEN a Moderator chooses Restore on a Hidden or Removed Item, THE StoryForge_Server SHALL make the Item Published.
11. WHEN a Moderator chooses Change category on a Post, THE StoryForge_Server SHALL give the Post the new Category.
12. WHEN a Moderator decides on an Item, THE StoryForge_Server SHALL close every open Report on the Item with that decision.
13. WHEN a Moderator closes a Report with "No rule broken" on an Item that Reports had hidden, THE StoryForge_Server SHALL make the Item Published.
14. WHEN an Item becomes Hidden or Removed, THE StoryForge_Server SHALL stop serving the Item and the Item's Pictures within 1 minute, including through Picture_Links issued earlier.
15. IF an entry in the Moderation_Queue passes its Deadline, THEN THE StoryForge_Server SHALL list the overdue entry as a problem on the Internal_Health_Page.
16. IF an Item stays Held for 30 days, THEN THE StoryForge_Server SHALL make the Item Rejected and add an Activity_Item for the author stating that the Item could not be reviewed in time.
17. THE Moderation_Tools SHALL identify Members by Community_Name, Public_Member_Id and account age, without the email.

### Requirement 18: Warnings, suspensions and bans

**User Story:** As a Moderator, I want to warn, suspend or ban members who break the rules, and as a member, I want to know why and how to ask for a review, so that the rules are enforced fairly.

#### Acceptance Criteria

1. WHEN a Moderator warns a Member, THE StoryForge_Server SHALL add an Activity_Item for the Member with the rule broken and the Review_Request action.
2. WHEN a Moderator suspends a Member for 1, 7 or 30 days, THE StoryForge_Server SHALL refuse the Member's Posts, Comments, Upvotes and Community_Name changes until the Suspension ends, with a Problem_Message that gives the end date.
3. WHEN a Moderator bans a Member, THE StoryForge_Server SHALL refuse the Member's Posts, Comments, Upvotes and Community_Name changes until a Moderator lifts the Ban, with a Problem_Message.
4. WHEN a Suspension or Ban starts, THE StoryForge_Server SHALL add an Activity_Item for the Member with the reason, the end date of a Suspension, a link to the Community_Rules_Page and the Review_Request action.
5. WHEN a Moderator bans a Member, THE StoryForge_Server SHALL remove the Member's Upvotes.
6. WHEN a Moderator bans a Member with the option "Remove all posts and comments", THE StoryForge_Server SHALL make every Item of the Member Removed.
7. WHEN the end date of a Suspension passes, THE StoryForge_Server SHALL lift the Suspension without a Moderator's action.
8. WHILE a Member is suspended or banned, THE StoryForge_App SHALL let the Member read the Feed, report, block, delete the Member's own Items and leave the Community.
9. FOR ALL suspended or banned Members, the StoryForge_Server SHALL refuse every Post, Comment and Upvote from the Member (permission property).
10. WHILE a Member is suspended or banned, THE StoryForge_App SHALL keep every feature outside the Community available to the Member.
11. WHEN a Moderator resets a Member's Community_Name, THE StoryForge_Server SHALL show the Member's Items under "Member" followed by the last 4 characters of the Public_Member_Id, and ask the Member for a new Community_Name before the Member's next Post, Comment or Upvote.

### Requirement 19: Audit trail

**User Story:** As the owner, I want a record of every moderation action and automatic decision, so that decisions can be checked, explained, and shown to the authorities when the law asks.

#### Acceptance Criteria

1. WHEN a Moderator acts (Approve, Hide, Remove, Restore, Change category, Suggestion_Status, Warning, Suspension, Ban, lifting a Suspension or Ban, name reset, closing a Report, deciding a Review_Request, Community_Mode, Legal_Hold), THE StoryForge_Server SHALL add one Audit_Log entry with the Moderator, the time in UTC, the action, the target, the rule or reason, and the state before and after.
2. WHEN the StoryForge_Server changes an Item_State without a Moderator (screening result, hiding by Reports, a Held Item rejected after 30 days, Flood_Mode), THE StoryForge_Server SHALL add one Audit_Log entry with "system" as the actor.
3. WHEN an Operator grants or removes the moderator role, or reads or exports a Restricted_Record, THE StoryForge_Server SHALL add one Audit_Log entry with the Operator, the time, the reason and, for a legal request, the request's reference.
4. THE StoryForge_Server SHALL refuse every request that changes or deletes an Audit_Log entry.
5. THE StoryForge_Server SHALL delete Audit_Log entries only through the retention purge.
6. FOR ALL sequences of moderation actions, the Audit_Log SHALL contain exactly one entry per action, in the order in which the actions took effect (invariant).
7. THE Audit_Log SHALL refer to Items and Members by id, without post text, comment text, pictures or email addresses.
8. THE Moderation_Tools SHALL show the Audit_Log entries for an Item or a Member, newest first.

### Requirement 20: Illegal content, legal orders and child sexual abuse material

**User Story:** As the owner, I want illegal content taken down within the legal time limits, and child sexual abuse material removed, preserved and reported as the law requires and shown to nobody, so that StoryForge protects children and keeps its legal protection as an intermediary.

#### Acceptance Criteria

1. WHEN a Moderator removes an Item under a court order or a government order, THE Moderation_Tools SHALL record the order's reference and date with the removal.
2. WHEN a Moderator removes an Item as illegal content, THE StoryForge_Server SHALL keep the Item, the Item's Pictures and the related Network_Records as Restricted_Records for 180 days after the removal.
3. WHERE a known-CSAM matching service is configured, IF a Picture matches known CSAM, THEN THE StoryForge_Server SHALL move the Picture to the Evidence_Store before any user can see the Picture.
4. WHERE a known-CSAM matching service is configured, IF a Picture matches known CSAM, THEN THE StoryForge_Server SHALL make the Post Rejected with a general reason, suspend the author's community access until the Grievance_Officer decides, and list the match as an urgent problem on the Internal_Health_Page.
5. WHEN a Moderator marks an Item as CSAM, THE StoryForge_Server SHALL stop serving the Item and the Item's Pictures within 1 minute, including through Picture_Links issued earlier.
6. WHEN a Moderator marks an Item as CSAM, THE StoryForge_Server SHALL move the Item, the Item's Pictures and the author's Network_Records to the Evidence_Store with a Legal_Hold of at least 180 days.
7. WHEN a Moderator marks an Item as CSAM, THE StoryForge_Server SHALL ban the author and make every other Item of the author Hidden until a Moderator reviews those Items.
8. WHEN a Moderator marks an Item as CSAM, THE Moderation_Tools SHALL open a reporting task for the Grievance_Officer that stays open until a Moderator records the reference of the report to the National Cyber Crime Reporting Portal or the police.
9. IF a CSAM reporting task is still open 24 hours after the task was opened, THEN THE StoryForge_Server SHALL list the task as an urgent problem on the Internal_Health_Page.
10. THE StoryForge_Server SHALL keep Evidence_Store contents out of the Moderation_Tools and readable only by Operators through logged server commands.

### Requirement 21: Published rules, grievances and reviews

**User Story:** As a member, or as anyone affected by a post, I want published rules, a named contact and a way to ask for a review of a decision, with stated response times, so that mistakes can be corrected.

#### Acceptance Criteria

1. THE Community_Rules_Page SHALL be readable without signing in and show the Community_Rules in English and Hindi, the child safety standards, the Grievance_Officer's name and contact details, how to complain, and the response times.
2. THE Community_Rules SHALL forbid, in plain language, CSAM and every kind of content listed in rule 3(1)(b) of the IT Rules 2021 as amended, including sexual content, content harmful to children, harassment, hate, impersonation, fake or edited pictures of real people, other people's private information, copyright infringement, threats to public order, malware and false information.
3. THE Community_Rules SHALL ask Members to post pictures of other people only with those people's permission.
4. THE Community_Rules SHALL explain automatic screening (including outside checking services), Reports, Blocks, Warnings, Suspensions, Bans, Review_Requests, the response times, and what happens to a Member's Items when the Member leaves the Community or deletes the account.
5. THE Community_Rules SHALL state the response times: 2 hours for Reports with an Urgent_Reason, 36 hours for other Reports, acknowledgement within 24 hours and a decision within 7 days for Review_Requests and other complaints, and 3 hours for court and government orders.
6. THE Community_Rules SHALL state that a person who disagrees with the Grievance_Officer's decision can appeal to the Grievance Appellate Committee within 30 days.
7. THE StoryForge_App SHALL link to the Community_Rules_Page from the Community_Screen menu, the join steps, and every removal, Suspension and Ban notice.
8. WHEN a Member chooses the Review_Request action on a decision, THE StoryForge_Server SHALL add the Review_Request to the Moderation_Queue with a Deadline of 7 days and add an Activity_Item for the Member confirming receipt.
9. THE StoryForge_Server SHALL accept one Review_Request per decision.
10. WHERE more than one Moderator exists, THE Moderation_Tools SHALL give each Review_Request to a Moderator other than the Moderator who made the decision.
11. WHEN a Moderator decides a Review_Request, THE StoryForge_Server SHALL keep or undo the decision as chosen and add an Activity_Item for the Member with the outcome.

### Requirement 22: In-app notifications

**User Story:** As a Member, I want to see in the app when someone replies to my post, when a suggestion I care about changes status and what happened to my reports, so that I can follow up without push notifications.

#### Acceptance Criteria

1. WHEN a Comment by another Member on a Member's Post is Published, THE StoryForge_Server SHALL add an Activity_Item for the Post's author, combining the unread Comments on one Post into one Activity_Item.
2. THE StoryForge_Server SHALL add Activity_Items for: Comments on the Member's Posts, Suggestion_Status changes (Requirement 13), screening results other than Pass, moderation decisions, Report outcomes, Review_Request outcomes, rules reminders and new Community_Rules versions.
3. THE Activity_List SHALL show Activity_Items newest first, with unread Activity_Items marked.
4. WHEN the user opens the Activity_List, THE StoryForge_Server SHALL mark the shown Activity_Items as read.
5. WHEN the user taps an Activity_Item, THE StoryForge_App SHALL open the Post, decision or Community_Rules that the Activity_Item is about.
6. WHILE the StoryForge_App is in the foreground, THE StoryForge_App SHALL fetch the number of unread Activity_Items when the app comes to the foreground, when the Community_Screen opens, and every 5 minutes.
7. THE StoryForge_App SHALL fetch the number of unread Activity_Items without delaying the app's start and without showing errors outside the Community_Screen.
8. THE StoryForge_App SHALL deliver Activity_Items only inside the app.

### Requirement 23: Leave the community or delete the account

**User Story:** As a Member, I want to remove everything I posted, either by leaving the community or by deleting my account, so that my writing and pictures do not stay online after I go.

#### Acceptance Criteria

1. THE Community_Screen menu SHALL offer Leave the community to Members.
2. WHEN a Member confirms Leave the community, THE StoryForge_Server SHALL delete the Member's Posts, Comments, Pictures, Upvotes, Blocks, Activity_Items and Community_Name, and keep the StoryForge account.
3. WHEN a user deletes the StoryForge account, THE StoryForge_Server SHALL delete the user's community data as in criterion 2 before the existing account deletion steps remove the account.
4. WHEN a Member's community data is deleted, THE StoryForge_Server SHALL stop serving the Member's Items and Pictures within 1 minute and erase the stored Pictures within 24 hours.
5. WHEN a Member's community data is deleted, THE StoryForge_Server SHALL delete the Comments of other users on the Member's Posts together with those Posts.
6. WHEN a Member's community data is deleted, THE StoryForge_Server SHALL remove the Member's identity from the Reports the Member sent and keep those Reports for Moderators.
7. IF a Member's Item has an open Report or a Legal_Hold when the Member's community data is deleted, THEN THE StoryForge_Server SHALL keep the Item as a Restricted_Record until the Report closes or the Legal_Hold ends, and for at most 180 days without a Legal_Hold.
8. WHEN a Member's community data is deleted, THE StoryForge_Server SHALL keep a Departed_Member_Record for 180 days and keep the Member's Community_Name unavailable to other Members for 180 days.
9. FOR ALL Members whose community data was deleted, no community response SHALL contain the Member's Items, Pictures, Upvotes or Community_Name, and the stored data about the Member SHALL be limited to Restricted_Records, Audit_Log entries and Reports without the Member's identity (property).
10. IF deleting a Member's community data stops part-way, THEN THE StoryForge_Server SHALL keep the Member's Items out of every user's view and complete the deletion within 24 hours through the purge.
11. THE StoryForge_App SHALL state in the Leave the community and "Delete my account" confirmations that the Member's Posts, Comments and Pictures are deleted, that Comments on the Member's Posts are deleted with the Posts, and that legal records are kept for 180 days.
12. WHEN a user signs out or deletes the account, THE StoryForge_App SHALL delete the Draft, the kept Feed page and the picture cache from the phone.

### Requirement 24: How long community data is kept

**User Story:** As a user and as the owner, I want every kind of community data to have a fixed lifetime, so that nothing is kept longer than the community or the law needs.

#### Acceptance Criteria

1. THE StoryForge_Server SHALL keep Published, Hidden and Held Items until the author deletes the Items, the author's community data is deleted, a Moderator removes the Items, or a Held Item is rejected after 30 days.
2. WHEN an author deletes an Item, THE StoryForge_Server SHALL erase the Item, the Item's earlier versions and the Item's Pictures within 24 hours, except an Item kept under Requirement 23 criterion 7.
3. THE StoryForge_Server SHALL erase Removed Items, with earlier versions and Pictures, 180 days after the removal unless a Legal_Hold applies.
4. THE StoryForge_Server SHALL erase Rejected Items and the Items' Pictures 30 days after the rejection unless a Review_Request is open or a Legal_Hold applies.
5. THE StoryForge_Server SHALL erase uploaded Pictures that belong to no Post 24 hours after the upload.
6. THE StoryForge_Server SHALL erase Network_Records 180 days after the upload that each Network_Record describes, unless a Legal_Hold applies.
7. THE StoryForge_Server SHALL erase closed Reports and closed Review_Requests 180 days after closing.
8. THE StoryForge_Server SHALL erase Audit_Log entries 1 year after the action unless a Legal_Hold applies.
9. THE StoryForge_Server SHALL erase Activity_Items 90 days after creation.
10. THE StoryForge_Server SHALL erase Departed_Member_Records 180 days after the departure unless a Legal_Hold applies.
11. WHEN an Operator lifts the Legal_Hold on Evidence_Store contents, THE StoryForge_Server SHALL erase those contents within 24 hours.
12. THE StoryForge_Server SHALL run the community purge at least once an hour and log the number of records and files erased of each kind.
13. FOR ALL kinds of community data, the purge SHALL leave no record or file older than the kind's lifetime plus 2 hours (invariant).
14. THE StoryForge_Server SHALL read every retention period from configuration, with the periods in this requirement as defaults.

### Requirement 25: Limits against spam, abuse and cost

**User Story:** As the owner, I want per-member limits, stricter limits for new accounts and a brake on floods, so that one person or a spam wave cannot flood the community, fill the disk or run up checking costs.

#### Acceptance Criteria

1. THE StoryForge_Server SHALL limit each Member to 10 Posts, 50 Comments, 20 Pictures and 200 Upvote changes per day, and each user to 20 Reports per day.
2. WHILE a Member's account is a New_Account, THE StoryForge_Server SHALL limit the Member to 2 Posts, 10 Comments and 4 Pictures per day.
3. THE StoryForge_Server SHALL limit each Member to 200 MB of stored Pictures, Feed_Pictures and Full_Pictures together.
4. THE StoryForge_Server SHALL limit each user to 30 community requests that change data per minute.
5. IF a request exceeds a limit, THEN THE StoryForge_Server SHALL refuse the request with a Problem_Message that names the limit and states when the user can continue.
6. THE StoryForge_Server SHALL count the daily limits and the storage limit from stored records, so that those limits hold while the per-minute rate limiter is unavailable.
7. WHEN more than 60 Posts or more than 300 Comments were sent across the Community in the past hour, THE StoryForge_Server SHALL switch Flood_Mode on.
8. WHILE Flood_Mode is on, THE Screening_Service SHALL give Hold to every Item from a New_Account.
9. WHILE Flood_Mode is on, THE StoryForge_Server SHALL list Flood_Mode as a problem on the Internal_Health_Page.
10. IF the day's calls to outside checking services reach the daily cap set in the StoryForge_Server configuration, THEN THE Screening_Service SHALL give Hold to new Items until 00:00 UTC.
11. IF the day's calls to outside checking services reach the daily cap, THEN THE StoryForge_Server SHALL list the cap as a problem on the Internal_Health_Page.
12. THE StoryForge_Server SHALL report on the Internal_Health_Page the number of Checking Items, the age of the oldest Checking Item, the number of overdue Moderation_Queue entries, Flood_Mode, and the total size of stored Pictures.

### Requirement 26: Slow networks, offline use, server outages and low-end phones

**User Story:** As a user with a weak connection or a low-cost phone, I want the community to load fast, tell me plainly when it cannot load, and keep the rest of the app working, so that a bad connection never blocks my editing.

#### Acceptance Criteria

1. WHILE the phone is on a Slow_Network, THE Feed SHALL show the text of the first page within 3 seconds of the Community_Screen opening.
2. THE StoryForge_Server SHALL send each Feed page of 20 Posts, without pictures, in at most 50 KB.
3. THE StoryForge_App SHALL keep the most recently loaded first page of the Feed, up to 20 Posts, on the phone.
4. WHILE the phone is offline, THE Community_Screen SHALL show the kept first page with a notice that the phone is offline and the time at which the page was loaded.
5. WHILE the phone is offline, THE StoryForge_App SHALL disable the Upvote, Comment and Report actions and state that the phone is offline.
6. IF a community request fails, THEN THE StoryForge_App SHALL try again at most 2 times with growing waits.
7. IF the StoryForge_Server does not answer within 15 seconds or answers with a server error after the retries, THEN THE Community_Screen SHALL show a Problem_Message that the Community is unavailable right now, the kept first page, and a Retry action.
8. IF the StoryForge_Server is unreachable, THEN THE StoryForge_App SHALL keep Home, Exports, the editor and export working as before this feature.
9. WHILE the user scrolls through 200 Posts with Pictures on the Reference_Low_End_Phone, THE StoryForge_App SHALL draw at least 30 frames per second and use at most 150 MB of memory above the StoryForge_App's use before the Community_Screen opened.

### Requirement 27: Privacy and security of community data

**User Story:** As a user, I want community data visible only to signed-in users, pictures delivered through short-lived links and my details protected, so that the community is not a privacy risk.

#### Acceptance Criteria

1. THE StoryForge_Server SHALL answer community requests only for users with a verified sign-in token.
2. THE StoryForge_Server SHALL serve Pictures only through Picture_Links, issued only to signed-in users who may see the Post.
3. IF a Post stops being visible to a user, THEN THE StoryForge_Server SHALL refuse the Picture_Links of the Post's Pictures for that user within 1 minute, including Picture_Links issued earlier.
4. THE StoryForge_Server SHALL show Checking, Held, Rejected and Hidden Items only to the Item's author and to Moderators, and Removed Items only to Moderators.
5. FOR ALL users and Items, the StoryForge_Server SHALL return an Item to a user only when the Item_State, the user's role, the Item's author and the user's Blocks allow the user to see the Item (property).
6. THE StoryForge_Server SHALL remove control characters other than line breaks, and Unicode direction-override characters, from post text, comment text, Report details and Community_Names before storing them.
7. THE StoryForge_Server SHALL log community requests without post text, comment text, Report details, Picture_Links, sign-in tokens or email addresses.
8. THE StoryForge_Server SHALL record a Network_Record for every Post, Comment and Picture upload, readable only by Operators through logged server commands.
9. THE StoryForge_App SHALL keep the Draft, the kept Feed page and the picture cache out of phone backups.

### Requirement 28: Community and "Report a problem" side by side

**User Story:** As a user, I want to know whether a message goes to everyone or only to the StoryForge team, so that I never post a private problem in public by mistake.

#### Acceptance Criteria

1. THE Composer SHALL state, above the text box, that every signed-in StoryForge user can see the Post, and link to Report a problem for messages that only the StoryForge team should read.
2. THE StoryForge_App SHALL state on the Report a problem screen that only the StoryForge team reads the report, and link to the Community for ideas the user wants other users to see and upvote.
3. THE StoryForge_App and the StoryForge_Server SHALL keep Report a problem as it is today: private to the team, an optional scrubbed error log, 5 reports an hour, kept 180 days and deleted with the account.

### Requirement 29: Existing features keep working

**User Story:** As a StoryForge user, I want everything that works today to keep working the same way, so that the Community adds to the app without breaking it.

#### Acceptance Criteria

1. THE StoryForge_App and the StoryForge_Server SHALL pass every existing automated test with the Community in place.
2. THE StoryForge_Server SHALL keep every existing API route, request and response unchanged, and add the Community under new versioned routes in /api/v1 described in OpenAPI.
3. WHEN 500 screening tasks are queued, THE StoryForge_Server SHALL start a newly queued clip analysis within 5 seconds of the time the clip analysis takes to start with no screening tasks queued.
4. THE StoryForge_Server SHALL keep the existing account deletion steps, checks and messages, with the community deletion added before the sign-in account is removed.
5. THE StoryForge_Server SHALL keep the existing purge, reaper and health checks working, with the community checks added.
6. WHILE running on the Reference_Low_End_Phone, THE StoryForge_App SHALL start within 10% of the start time of the version before this feature.
7. THE Project_Docs SHALL describe the Community's routes, configuration, limits, retention periods, moderation procedures (including the CSAM reporting procedure and the 3-hour order procedure) and migrations, and add the community items to docs/RELEASE_CHECKLIST.md: legal review of the Community_Rules, the privacy policy update, the Play Data safety answers and the content rating questionnaire.

### Requirement 30: Tests and evidence

**User Story:** As the owner, I want automated tests and recorded evaluations for permissions, limits, metadata removal, moderation and deletion, so that "done" rests on evidence.

#### Acceptance Criteria

1. THE Community_Test_Suite SHALL include, for every community request that changes data, a test that a user who does not own the Item, or a user without the moderator role making a moderation request, is refused and the stored data is unchanged.
2. THE Community_Test_Suite SHALL include property-based tests for every property in this document: Picture_Metadata and GPS removal on the phone and on the server, upright orientation, character counts, Name_Key uniqueness, no email or account id in responses, at most one Post per Draft, Upvote counts, paging, visibility by Item_State, Blocks, the Audit_Log, deletion and the purge lifetimes.
3. THE Community_Test_Suite SHALL test every limit in Requirement 25 at the limit and one above, for ordinary Members, New_Accounts, Flood_Mode and the checking cap.
4. THE Community_Test_Suite SHALL include an end-to-end test of each moderation flow: Hold then Approve; Report, Hide, Remove, Review_Request and Restore; hiding by an Urgent_Reason; hiding by 3 Reports; a Warning; a Suspension that ends on time; a Ban with removal of all Items; a name reset; each Community_Mode; and marking CSAM with the reporting task.
5. THE Community_Test_Suite SHALL include tests that banned and suspended Members cannot post, comment or upvote, and that blocked Members' Items are absent from the blocker's Feed, Post_Screen and Activity_List.
6. THE Community_Test_Suite SHALL include deletion tests for Leave the community and for account deletion that search the database and file storage for any remaining data of the Member other than Restricted_Records, Audit_Log entries and Reports without the Member's identity.
7. THE Community_Test_Suite SHALL test known-CSAM matching only with the test images or test hashes that the matching service supplies for testing.
8. THE Community_Test_Suite SHALL contain only lawful test material, made by the team or licensed for testing.
9. WHEN the Screening_Service runs on the Screening_Evaluation_Set, THE Community_Test_Suite SHALL record in docs/AI_EVALUATION.md, for each check and each language, the share of harmful samples found and the share of harmless samples held or rejected, with the date and the checking services and versions used.
10. IF the latest evaluation finds less than 90% of the harmful pictures, or less than 80% of the harmful texts in English, Hindi or Hinglish, THEN THE Screening_Service SHALL give Hold to every Item from a New_Account until a new evaluation meets those targets.
11. WHEN a release with the Community is prepared, THE Community_Test_Suite SHALL run the picture preparation, Feed scrolling, offline and low-storage tests on a real Android phone and on the Reference_Low_End_Phone, and record the results in docs/ENGINEERING.md.
