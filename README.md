# Finger Pose UI/UX Example

<img src="docs/order.gif" width="360" alt="Ordering food on an iPad by pointing and pinching in the air, with the total going up">

An example iPad app that uses hand gestures as an interface. It recognizes hand shapes from the live camera, tracks your index fingertip as a cursor, and lets you press on-screen buttons and drag cards with a pinch.

It is written in Swift and SwiftUI with [MediaPipe Gesture Recognizer](https://ai.google.dev/edge/mediapipe/solutions/vision/gesture_recognizer). Hand tracking runs on the device and no video is sent anywhere. Voice notes and voice orders are the exception: see [Voice notes](#voice-notes).

The app opens on **voice order**, where food stand staff say an order and get a table with a total. **Demos** opens a **hands-free vehicle inspection checklist**, for people who need to enter data while their hands are dirty, gloved or busy. It links to a **burger order demo** and a **gesture playground** for trying every gesture.

## Inspection checklist

<img src="docs/demo.gif" width="360" alt="Hand gestures answering an inspection checklist on an iPad: pinching OK, holding a thumb up, and sliding to set a number">

- One question per screen with large buttons, then a review page where any answer can be changed.
- Hold 👍 for one second to answer OK or save a number. The thumb must be released before it can answer again.
- Point and pinch to press any button. "Not OK" asks for a reason.
- For numbers, pinch the value and slide sideways, or press − and +. Nothing can be saved until a value is set.
- Hold ✋ for 1.5 seconds to pause gestures while working, and again to resume.
- Progress is saved on the device after every answer. Finishing writes a CSV, which you can share or find in the Files app.

The checks and limits are samples, not a real inspection standard. Edit `ChecklistItem.all` in `Inspection.swift` to use your own.

### Voice notes

After the last question, press the microphone and speak in Japanese or English. The text is added to the review page and the CSV, and can be corrected by touch.

Where the device supports it, speech is recognized on the device. Otherwise the audio is sent to Apple and an internet connection is needed. The page shows which applies.

## Burger order demo

The quickest way to see how it works. Pinch food to add it and watch the total change, pinch Undo to remove the last item, and hold 👍 to order. The menu is made up and nothing is charged; edit `MenuItem.all` in `Order.swift` to change it.

## Voice order

Staff hold a fist ✊ to start (or press **Speak**), open the hand ✋ to stop, and say the order in English or [Japanese](#japanese), close to the iPad, such as "two hot dogs with onion and ketchup, one with no pickles, and a Coke". After they confirm what was heard, it becomes a table with a total. Words that were guessed are dark yellow, and words that were not understood are orange and underlined. Speaking again adds to the order. Toppings said alone, such as "ketchup and mustard", go onto an item already ordered; the pop-up offers the latest item first. **Undo** takes back the last pick or deletion, and **New order** clears the table for the next customer. The text can be corrected by touch. **Last order** brings back the one that was cleared. Hold 👍 or press **Confirm** to finish: a thank you page shows the order number and total, and a fist ✊ starts the next order.

Confirmed orders are numbered from 1 each day and listed under **Orders**, with the day's sales. An order can be cancelled there. Each day is saved as `orders-<date>.csv` in the `Orders` folder in the Files app, with one row for each item, and can also be shared. Orders are kept on the device only.

Each item has buttons to delete it and to change its quantity. Point ☝️ and pinch 🤏 to press the buttons without touching the screen.

Press **Edit menu** to add, change, reorder or delete items and toppings. **Import menu** gives you a template CSV to fill in, and shows what is in your file before using it. The menu is saved as `menu.csv`, which can also be edited in the Files app:

```csv
number,type,name,price,also_heard_as
1,item,Hot dog,3.50,dog
4,item,Drink,2.00,soda|coke|cola
12,topping,Pickles,0.25,
15,topping,Chili sauce,0.50,chili|chilli|chili source
```

Everything has a number, which can be said instead of the name: "two number ones with 12 and 15". Say "number" before an item, because a plain number is a quantity. Toppings can be said as plain numbers after "with" or "no". If the `number` column is missing or blank, items are numbered from 1 and toppings from 11.

Put words the app mishears in `also_heard_as`, separated by `|`. Plurals are added automatically. Only words on the menu are ordered; see `OrderParser.swift` for the rules. Speech is recognized on the device where supported, and otherwise sent to Apple.

Apple's recognizer can return several guesses, and the app uses the one that fits the menu best. Once what was said matches the menu well enough and the speaker pauses, a pop-up asks "Did you mean…" with up to three orders. Words that are not on the menu are replaced by the menu names most like them. Hold up 1, 2 or 3 fingers, or tap, to pick one; only then is the table filled. Listening starts again when the pop-up closes, until an open hand ✋ stops it. Hold a fist ✊ to speak again. `threshold` in `OrderParser.swift` sets how good the match must be.

### Japanese

Switch to 日本語 at the top of the page to order in Japanese: 「ホットドッグ、玉ねぎ抜きで2つ」, 「ホットドッグ2つ、1つは玉ねぎ抜きで」 or, with menu numbers, 「1番を2つ、12番入りで」. This menu is a separate file, `menu-ja.csv`, with the same column names and prices in yen. It can be saved from Excel as UTF-8 or Shift JIS. The rules are in `JapaneseOrderParser.swift`.

### Accuracy test

**Accuracy test** shows about 20 orders made from your menu. Read each one aloud, then press **Compare** to run the recordings through on-device and server recognition and count the orders understood correctly. Read them again with the other microphone setting to compare that too. Recordings and results are saved in `SpeechTest` in the Files app, separately for each speaker. The server test sends the recordings to Apple and can be turned off.

## Playground gestures

| Gesture | Result |
|---|---|
| ✋ Open hand | Paper |
| ✊ Fist | Rock |
| ✌️ Two fingers | Scissors or Peace (same hand shape, so a switch in the app picks the name) |
| 👍 Thumb up | Thumbs up |
| ☝️ Index finger, any direction | Shows a cursor at the fingertip with its screen coordinates |
| 🤏 Thumb to index fingertip, while pointing | Clicks the button under the cursor |
| 🤏 Hold the pinch over a card and move | Drags the card; open the fingers to drop it |

## Requirements

- An iPad or iPhone with iOS/iPadOS 15 or later. The simulator has no camera, so it can only run the tests.
- Xcode and [CocoaPods](https://cocoapods.org)

Developed with Xcode 26.6 and run on an iPad (7th generation) with iPadOS 18.7.

## Setup

```sh
git clone https://github.com/northwindapps/fingerPoseUIUX-example.git
cd fingerPoseUIUX-example
pod install
open ipadCamera.xcworkspace
```

In Xcode:

1. Select the **ipadCamera** target, open **Signing & Capabilities**, and choose your own team.
2. Change the bundle identifier to one of your own.
3. Select your device, press **Run**, and allow camera access.

Open the `.xcworkspace`, not the `.xcodeproj`.

## How it works

1. `CameraModel` sends upright 720p camera frames to MediaPipe, which returns a gesture label and 21 hand points. Late frames are dropped so delay does not build up.
2. `Pointing` checks whether only the index finger is extended. MediaPipe's own label covers pointing up only; this check works in any direction.
3. `GestureStabilizer` accepts a gesture only after it repeats for several frames, which stops flicker.
4. `PinchDetector` measures the gap between thumb and index fingertips relative to palm size. The cursor freezes as the fingers close, so the click lands where you aimed. A held pinch clicks once, and a fist is ignored.
5. `PinchDrag` moves the cursor with the hand while the pinch is held, and `CardBoard` moves the grabbed card. A drag survives losing sight of the hand for a few frames.

The cursor shows where the fingertip appears in the camera picture, not the spot on the screen that the finger is aimed at. Coordinates are in screen points, with (0, 0) at the top left.

## Tuning

| Setting | File | Default | Effect |
|---|---|---|---|
| `minimumScore` | `HandGesture.swift` | 0.5 | Raise it to reject uncertain gestures |
| `requiredFrames` | `HandGesture.swift` | 5 | Lower it for a faster response, raise it for less flicker |
| `closeGap` | `Pinch.swift` | 0.25 | Raise it if pinches are missed, lower it if it clicks by accident |
| `openGap` | `Pinch.swift` | 0.35 | How far the fingers must open before the next click |

## Adding a clickable button to the playground

1. Add a case to `AirTarget`.
2. In `ContentView`, add `.overlay { outline(.yourCase, hovered: hovered) }` to the button.
3. Handle the case in `press(_:)`.

## Known limits

- One hand at a time.
- Gloves have not been tested.
- Voice orders are sometimes misheard and have to be said again, and there is a delay before the pop-up appears. They have not been tested at a real food stand.
- Voice notes may be less accurate in noisy places.
- In landscape, the review page may need scrolling, which works by touch only.
- Pointing straight at the camera is unreliable, because the finger looks short and the thumb and index finger can appear to touch.
- Pinch and drag work well in hands-on use on an iPad (7th generation), but the automated tests cover them with simulated values only.

## Tests

Press **Cmd-U** in Xcode with a simulator selected. The tests run the recognizer on sample photos and check the pointing, pinch, click, drag and checklist logic.

## Credits

The hand gesture model (`gesture_recognizer.task`) and the sample photos in the tests come from Google's [MediaPipe](https://github.com/google-ai-edge/mediapipe) project.

## License

The code is under the [MIT License](LICENSE). The MediaPipe model and sample photos are Google's and are not covered by it.
