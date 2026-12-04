# Pakistan national anthem ringtone — source and rights notes

Proposed asset: "Pakistani national anthem - United States Navy Band.ogg"

Source page:
https://commons.wikimedia.org/wiki/File:Pakistani_national_anthem_-_United_States_Navy_Band.ogg

Original file:
https://upload.wikimedia.org/wikipedia/commons/3/3a/Pakistani_national_anthem_-_United_States_Navy_Band.ogg

Wikimedia Commons describes this as an instrumental performance by the United States Navy Band circa 2003. The file page marks the performance public domain in the United States because it is a U.S. federal-government work, and marks the underlying composition public domain in countries applying a life-plus-70-years-or-shorter term. The page itself warns that some countries have longer terms.

Implementation guardrails:
- Intended only for users whose selected/profile country is Pakistan.
- Do not replace or modify outgoing ringback, voice/video calling, WebRTC, ICE, or Cloudflare TURN code.
- Keep the existing default incoming ringtone as fallback.
- Before shipping, confirm the rights position for distribution in the app's target markets and retain this source record.
- The audio binary is not included by this documentation-only commit. Do not reference this asset from Flutter until the actual file has been added and verified.
