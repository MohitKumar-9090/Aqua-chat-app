const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { onValueUpdated, onValueCreated } = require("firebase-functions/v2/database");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const admin = require("firebase-admin");

admin.initializeApp();

const db = admin.firestore();

function connectionIdFor(uidA, uidB) {
  return [uidA, uidB].sort().join("_");
}

/**
 * Triggered when a new message is written to a chat.
 * Updates unread counts, increments notification metrics, and pushes FCM alerts.
 */
exports.onNewMessage = onDocumentCreated("chats/{chatId}/messages/{messageId}", async (event) => {
  const data = event.data.data();
  if (!data) return;

  const type = data.type || "text";
  // Skip notifications for events, calls, and deleted message updates
  if (type === "deleted" || type === "call" || type === "event") {
    console.log(`Skipping notification for message type: ${type}`);
    return;
  }

  const chatId = event.params.chatId;
  const messageId = event.params.messageId;
  const senderId = data.senderId;
  const body = data.body || "";

  try {
    // 1. Fetch Chat Document to identify participants and titles
    const chatDoc = await db.collection("chats").doc(chatId).get();
    if (!chatDoc.exists) {
      console.error(`Chat doc not found: ${chatId}`);
      return;
    }

    const chatData = chatDoc.data();
    const participantIds = chatData.participantIds || [];
    const mutedBy = chatData.mutedBy || [];
    const chatTitle = chatData.title || "AquaChat";
    const chatType = chatData.type || "direct";

    if (chatType === "direct") {
      const otherUid = participantIds.find((uid) => uid !== senderId);
      if (!otherUid) return;
      const connectionDoc = await db
        .collection("connections")
        .doc(connectionIdFor(senderId, otherUid))
        .get();
      if (connectionDoc.exists && connectionDoc.data().status !== "connected") {
        console.log(`Skipping notification for disconnected chat ${chatId}`);
        return;
      }
    }

    // 2. Fetch Sender Profile Details
    let senderName = data.senderName || "User";
    let senderPhotoUrl = "";

    const senderUserDoc = await db.collection("users").doc(senderId).get();
    if (senderUserDoc.exists) {
      const senderUserData = senderUserDoc.data();
      senderName = senderUserData.displayName || senderName;
      senderPhotoUrl = senderUserData.photoUrl || "";
    }

    // 3. Process recipients (all participants except sender)
    const recipients = participantIds.filter((uid) => uid !== senderId);
    if (recipients.length === 0) return;

    // 3. Send FCM messages to each recipient. Unread state is derived from
    // readState.{uid}.lastReadAt on the client and must not be incremented here.
    for (const recipientUid of recipients) {
      const isMuted = mutedBy.includes(recipientUid);

      // Fetch recipient tokens
      const recipientUserDoc = await db.collection("users").doc(recipientUid).get();
      if (!recipientUserDoc.exists) continue;

      const recipientData = recipientUserDoc.data();
      const fcmTokens = recipientData.fcmTokens || [];
      if (fcmTokens.length === 0) continue;

      const truncatedBody = body.length > 200 ? body.substring(0, 200) + "..." : body;
      const notificationTitle = chatType === "direct" ? senderName : chatTitle;
      const notificationBody = chatType === "direct" ? truncatedBody : `${senderName}: ${truncatedBody}`;

      const payload = {
        notification: {
          title: notificationTitle,
          body: notificationBody,
        },
        data: {
          type: "chat",
          chatId: chatId,
          messageId: messageId,
          senderId: senderId,
          senderName: senderName,
          senderPhotoUrl: senderPhotoUrl,
          body: truncatedBody,
          messageType: type,
          chatType: chatType,
          chatTitle: chatTitle,
          silent: isMuted ? "true" : "false",
        },
      };

      // Send message to all tokens for this user
      const response = await admin.messaging().sendEachForMulticast({
        tokens: fcmTokens,
        notification: payload.notification,
        data: payload.data,
        android: {
          priority: "high",
          notification: {
            sound: "default",
            clickAction: "FLUTTER_NOTIFICATION_CLICK",
            channelId: "messages_channel",
          },
        },
        apns: {
          payload: {
            aps: {
              alert: {
                title: payload.notification.title,
                body: payload.notification.body,
              },
              sound: "default",
              badge: 1,
            },
          },
        },
      });

      // Cleanup expired or unregistered tokens
      const tokensToRemove = [];
      response.responses.forEach((resp, index) => {
        if (!resp.success) {
          const errorCode = resp.error.code;
          if (
            errorCode === "messaging/invalid-registration-token" ||
            errorCode === "messaging/registration-token-not-registered"
          ) {
            tokensToRemove.push(fcmTokens[index]);
          }
        }
      });

      if (tokensToRemove.length > 0) {
        console.log(`Removing ${tokensToRemove.length} invalid tokens for user: ${recipientUid}`);
        await db.collection("users").doc(recipientUid).update({
          fcmTokens: admin.firestore.FieldValue.arrayRemove(...tokensToRemove),
        });
      }
    }
  } catch (error) {
    console.error("Error sending message notifications: ", error);
  }
});

/**
 * Triggered when a user's RTDB presence changes.
 * Presence is intentionally separate from delivery receipts.
 */
exports.onPresenceChange = onValueUpdated("presence/{uid}", async (event) => {
  const uid = event.params.uid;
  console.log(`Presence changed for ${uid}; delivery receipts are updated by message receipt handlers.`);
});

/**
 * Scheduled job to cleanup statuses older than 24 hours.
 * Runs once every hour.
 */
exports.cleanupExpiredStatuses = onSchedule("every 60 minutes", async (event) => {
  const now = admin.firestore.Timestamp.now();
  console.log(`Starting status cleanup job at ${now.toDate().toISOString()}`);

  try {
    const expiredSnap = await db.collection("statuses").where("expiresAt", "<", now).limit(500).get();
    if (expiredSnap.empty) {
      console.log("No expired statuses to clean up.");
      return;
    }

    const batch = db.batch();
    expiredSnap.docs.forEach((doc) => {
      batch.delete(doc.ref);
    });

    await batch.commit();
    console.log(`Successfully deleted ${expiredSnap.size} expired statuses.`);
  } catch (error) {
    console.error("Error during status cleanup job: ", error);
  }
});

/**
 * Triggered when a call trigger is written to the RTDB /userIncoming/{uid}/{callId}.
 * Sends a high-priority FCM call message to wake up the recipient device.
 */
exports.onIncomingCall = onValueCreated("userIncoming/{uid}/{callId}", async (event) => {
  const data = event.data.val();
  if (!data) return;

  const uid = event.params.uid;
  const callId = event.params.callId;
  const callerId = data.from;
  const callerName = data.callerName || "AquaChat User";
  const type = data.type || "audio"; // audio or video
  const isVideo = (type === "video" || data.callType === "video") ? "true" : "false";
  const sdp = data.offer ? data.offer.sdp : "";

  try {
    const recipientUserDoc = await db.collection("users").doc(uid).get();
    if (!recipientUserDoc.exists) return;

    const recipientData = recipientUserDoc.data();
    const fcmTokens = recipientData.fcmTokens || [];
    if (fcmTokens.length === 0) return;

    const titleText = isVideo === "true" ? "Incoming Video Call" : "Incoming Voice Call";
    const bodyText = `from ${callerName}`;

    const response = await admin.messaging().sendEachForMulticast({
      tokens: fcmTokens,
      notification: {
        title: titleText,
        body: bodyText,
      },
      data: {
        type: "call",
        callId: callId,
        callerId: callerId,
        callerName: callerName,
        isVideo: isVideo,
        sdp: sdp,
      },
      android: {
        priority: "high",
        notification: {
          sound: "default",
          clickAction: "FLUTTER_NOTIFICATION_CLICK",
          channelId: "calls_channel",
        },
      },
      apns: {
        payload: {
          aps: {
            alert: {
              title: titleText,
              body: bodyText,
            },
            sound: "default",
            badge: 1,
          },
        },
      },
    });

    console.log(`Successfully sent incoming call notification to user: ${uid}`);

    // Cleanup expired tokens
    const tokensToRemove = [];
    response.responses.forEach((resp, index) => {
      if (!resp.success) {
        const errorCode = resp.error.code;
        if (
          errorCode === "messaging/invalid-registration-token" ||
          errorCode === "messaging/registration-token-not-registered"
        ) {
          tokensToRemove.push(fcmTokens[index]);
        }
      }
    });

    if (tokensToRemove.length > 0) {
      console.log(`Removing ${tokensToRemove.length} invalid tokens for user: ${uid}`);
      await db.collection("users").doc(uid).update({
        fcmTokens: admin.firestore.FieldValue.arrayRemove(...tokensToRemove),
      });
    }
  } catch (error) {
    console.error("Error sending incoming call notification: ", error);
  }
});
