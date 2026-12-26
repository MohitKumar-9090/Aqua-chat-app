const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { onValueUpdated, onValueCreated, onValueDeleted } = require("firebase-functions/v2/database");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const admin = require("firebase-admin");

admin.initializeApp();

const db = admin.firestore();

const notificationEvents = db.collection("_notificationEvents");

function isInvalidTokenError(error) {
  return error && (
    error.code === "messaging/invalid-registration-token" ||
    error.code === "messaging/registration-token-not-registered"
  );
}

async function pushTokens(user) {
  const device = await user.ref.collection("private").doc("push").get();
  return [...new Set([...(user.get("fcmTokens") || []), ...(device.get("fcmTokens") || [])])].slice(-20);
}

async function removeInvalidTokens(uid, tokens, response) {
  const invalidTokens = response.responses
    .map((result, index) => (!result.success && isInvalidTokenError(result.error) ? tokens[index] : null))
    .filter(Boolean);
  if (invalidTokens.length) {
    const account = db.collection("users").doc(uid);
    await account.collection("private").doc("push").set({ fcmTokens: admin.firestore.FieldValue.arrayRemove(...invalidTokens) }, { merge:true });
    await account.update({
      fcmTokens: admin.firestore.FieldValue.arrayRemove(...invalidTokens),
    });
  }
}

// Firebase event delivery is at-least-once.  This ledger makes the push side
// effect idempotent without exposing the records to clients.
async function claimNotificationEvent(id, metadata) {
  const ref = notificationEvents.doc(id);
  const now = Date.now();
  return db.runTransaction(async (transaction) => {
    const existing = await transaction.get(ref);
    if (existing.exists) {
      const event = existing.data();
      // A retry after a crash needs to take over a stale processing claim, but
      // a concurrent at-least-once delivery must not send twice immediately.
      const isStale = event.status !== "sent" &&
        (event.claimedAtMs || 0) < now - 2 * 60 * 1000;
      if (!isStale) return false;
    }
    transaction.set(ref, {
      ...metadata,
      status: "processing",
      claimedAtMs: now,
      attempts: admin.firestore.FieldValue.increment(1),
      createdAt: existing.exists ?
        existing.data().createdAt || admin.firestore.FieldValue.serverTimestamp() :
        admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    return true;
  });
}

function connectionIdFor(uidA, uidB) {
  return [uidA, uidB].sort().join("_");
}

/**
 * Triggered when a new message is written to a chat.
 * Updates unread counts, increments notification metrics, and pushes FCM alerts.
 */
exports.onNewMessage = onDocumentCreated({
  document: "chats/{chatId}/messages/{messageId}",
  retry: true,
}, async (event) => {
  const data = event.data.data();
  if (!data) return;

  const type = data.type || "text";
  // Skip notifications for events, calls, and deleted message updates
  if (type === "deleted" || type === "call" || type === "event") {
    console.log('[Aqua Chat] Notification or cleanup event.');
    return;
  }

  const chatId = event.params.chatId;
  const messageId = event.params.messageId;
  const senderId = data.senderId;
  const body = data.body || "";

  if (!senderId) {
    console.warn('[Aqua Chat] Notification or cleanup event.');
    return;
  }

  const eventId = `message_${messageId}`;
  if (!await claimNotificationEvent(eventId, { type: "chat", chatId, messageId })) {
    console.log('[Aqua Chat] Notification or cleanup event.');
    return;
  }

  try {
    // 1. Fetch Chat Document to identify participants and titles
    const chatDoc = await db.collection("chats").doc(chatId).get();
    if (!chatDoc.exists) {
      console.error('[Aqua Chat] Notification or cleanup event.');
      return;
    }

    const chatData = chatDoc.data();
    const participantIds = chatData.participantIds || [];
    const mutedBy = chatData.mutedBy || [];
    const chatTitle = chatData.title || "AquaChat";
    const chatType = chatData.type || "direct";

    if (!participantIds.includes(senderId)) {
      console.warn('[Aqua Chat] Notification or cleanup event.');
      await notificationEvents.doc(eventId).update({ status: "ignored" });
      return;
    }

    if (chatType === "direct") {
      const otherUid = participantIds.find((uid) => uid !== senderId);
      if (!otherUid) return;
      const connectionDoc = await db
        .collection("connections")
        .doc(connectionIdFor(senderId, otherUid))
        .get();
      if (connectionDoc.exists && connectionDoc.data().status !== "connected") {
        console.log('[Aqua Chat] Notification or cleanup event.');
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
      const fcmTokens = await pushTokens(recipientUserDoc);
      if (fcmTokens.length === 0) continue;

      const truncatedBody = body.length > 200 ? body.substring(0, 200) + "..." : body;
      const showPreview = recipientData.notificationPreview !== false;
      const notificationTitle = showPreview ? (chatType === "direct" ? senderName : chatTitle) : "AquaChat";
      const notificationBody = showPreview ?
        (chatType === "direct" ? truncatedBody : `${senderName}: ${truncatedBody}`) :
        "New message";

      // A high-priority data message is required for the client-owned rich
      // notification (grouping and RemoteInput). It is not a promise that an
      // Android device force-stopped by the user, or an aggressive OEM power
      // manager, will run application code; see the client limitations doc.
      const payload = {
        data: {
          type: "chat",
          eventId,
          chatId: chatId,
          messageId: messageId,
          senderId: senderId,
          senderName: senderName,
          senderPhotoUrl: senderPhotoUrl,
          title: notificationTitle,
          body: notificationBody,
          messageType: type,
          chatType: chatType,
          chatTitle: chatTitle,
          preview: showPreview ? "true" : "false",
          silent: isMuted ? "true" : "false",
        },
      };

      // Send message to all tokens for this user
      const response = await admin.messaging().sendEachForMulticast({
        tokens: fcmTokens,
        data: payload.data,
        android: {
          priority: "high",
          ttl: 86400000,
        },
      });

      await removeInvalidTokens(recipientUid, fcmTokens, response);
    }
    await notificationEvents.doc(eventId).update({
      status: "sent",
      sentAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  } catch (error) {
    await notificationEvents.doc(eventId).update({
      status: "failed", error: String(error).slice(0, 240),
    }).catch(() => {});
    console.error('[Aqua Chat] Notification or cleanup event.');
    throw error;
  }
});

/**
 * Triggered when a user's RTDB presence changes.
 * Presence is intentionally separate from delivery receipts.
 */
exports.onPresenceChange = onValueUpdated("presence/{uid}", async (event) => {
  const uid = event.params.uid;
  console.log('[Aqua Chat] Notification or cleanup event.');
});

/**
 * Scheduled job to cleanup statuses older than 24 hours.
 * Runs once every hour.
 */
exports.cleanupExpiredStatuses = onSchedule("every 60 minutes", async (event) => {
  const now = admin.firestore.Timestamp.now();
  console.log('[Aqua Chat] Notification or cleanup event.');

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
    console.log('[Aqua Chat] Notification or cleanup event.');
  } catch (error) {
    console.error("Error during status cleanup job: ");
  }
});

/**
 * Triggered when a call trigger is written to the RTDB /userIncoming/{uid}/{callId}.
 * Sends a high-priority FCM call message to wake up the recipient device.
 */
exports.onIncomingCall = onValueCreated({
  ref: "userIncoming/{uid}/{callId}",
  retry: true,
}, async (event) => {
  const uid = event.params.uid;
  const callId = event.params.callId;
  const eventId = `call_${callId}`;
  if (!await claimNotificationEvent(eventId, { type: "call", callId, recipientUid: uid })) {
    console.log('[Aqua Chat] Notification or cleanup event.');
    return;
  }

  // Read the authoritative signalling record.  The trigger payload is client
  // writable and must not be trusted for caller identity or call state.
  const callSnapshot = await admin.database().ref(`calls/${callId}`).once("value");
  const call = callSnapshot.val();
  if (!call || call.status !== "ringing" || call.receiverId !== uid || !call.from) {
    await notificationEvents.doc(eventId).update({ status: "ignored" });
    return;
  }

  const callerId = call.from;
  const callerDoc = await db.collection("users").doc(callerId).get();
  const caller = callerDoc.exists ? callerDoc.data() : {};
  const callerName = caller.displayName || call.callerName || "AquaChat User";
  const callerPhotoUrl = caller.photoUrl || "";
  const type = call.type || "audio";
  const isVideo = (type === "video" || call.callType === "video") ? "true" : "false";

  try {
    const recipientUserDoc = await db.collection("users").doc(uid).get();
    if (!recipientUserDoc.exists) return;

    const recipientData = recipientUserDoc.data();
    const fcmTokens = await pushTokens(recipientUserDoc);
    if (fcmTokens.length === 0) return;

    const response = await admin.messaging().sendEachForMulticast({
      tokens: fcmTokens,
      data: {
        type: "call",
        eventId: eventId,
        callId: callId,
        callerId: callerId,
        callerName: callerName,
        callerPhotoUrl: callerPhotoUrl,
        isVideo: isVideo,
      },
      android: {
        priority: "high",
        ttl: 30000,
      },
    });

    console.log('[Aqua Chat] Notification or cleanup event.');

    await removeInvalidTokens(uid, fcmTokens, response);
    await notificationEvents.doc(eventId).update({
      status: "sent",
      sentAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  } catch (error) {
    await notificationEvents.doc(eventId).update({
      status: "failed", error: String(error).slice(0, 240),
    }).catch(() => {});
    console.error('[Aqua Chat] Notification or cleanup event.');
    throw error;
  }
});

/** Cancels a ringing notification as soon as its RTDB trigger is cleared. */
exports.onIncomingCallCleared = onValueDeleted({
  ref: "userIncoming/{uid}/{callId}",
  retry: true,
}, async (event) => {
  const uid = event.params.uid;
  const callId = event.params.callId;
  const eventId = `call_cancel_${callId}`;
  if (!await claimNotificationEvent(eventId, { type: "call_cancel", callId, recipientUid: uid })) {
    return;
  }
  try {
    // Accepting a call intentionally clears the trigger too. Do not race an
    // accepted WebRTC session with a stale cancellation notification.
    const callSnapshot = await admin.database().ref(`calls/${callId}`).once("value");
    if (callSnapshot.exists() && callSnapshot.val().status === "accepted") {
      await notificationEvents.doc(eventId).update({ status: "ignored" });
      return;
    }
    const user = await db.collection("users").doc(uid).get();
    const tokens = user.exists ? await pushTokens(user) : [];
    if (tokens.length) {
      const response = await admin.messaging().sendEachForMulticast({
        tokens,
        data: { type: "call_cancel", eventId, callId },
        android: { priority: "high", ttl: 30000 },
      });
      await removeInvalidTokens(uid, tokens, response);
    }
    await notificationEvents.doc(eventId).update({
      status: "sent",
      sentAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  } catch (error) {
    await notificationEvents.doc(eventId).update({
      status: "failed", error: String(error).slice(0, 240),
    }).catch(() => {});
    console.error('[Aqua Chat] Notification or cleanup event.');
    throw error;
  }
});
