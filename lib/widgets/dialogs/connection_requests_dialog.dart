import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../utils/constants.dart';
import '../../services/firestore_service.dart';
import '../../providers/auth_provider.dart';
import '../../models/connection_request_model.dart';
import '../../models/user_model.dart';
import '../user_avatar.dart';

class ConnectionRequestsDialog extends StatelessWidget {
  const ConnectionRequestsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final firestoreService = Provider.of<FirestoreService>(context);
    final currentUser = Provider.of<AuthProvider>(context).appUser;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      child: Container(
        padding: const EdgeInsets.all(kDefaultPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const SizedBox(width: 48),
                const Text(
                  'Connection Requests',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: kTextPrimaryColor,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 20),
            if (currentUser == null)
              const CircularProgressIndicator()
            else
              StreamBuilder<List<ConnectionRequestModel>>(
                stream: firestoreService.getConnectionRequests(currentUser.uid),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const CircularProgressIndicator();
                  }
                  if (!snapshot.hasData || snapshot.data!.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Text(
                        'No connection requests',
                        style: TextStyle(color: kTextSecondaryColor),
                      ),
                    );
                  }

                  final requests = snapshot.data!;
                  return Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: requests.length,
                      itemBuilder: (context, index) {
                        final req = requests[index];
                        return FutureBuilder<AppUser?>(
                          future: firestoreService.getUserData(req.senderId),
                          builder: (context, userSnapshot) {
                            final sender = userSnapshot.data;
                            final senderName =
                                sender?.displayName ??
                                sender?.username ??
                                "User ${req.senderId.substring(0, 6)}";
                            final photoUrl = sender?.photoUrl;

                            return ListTile(
                              leading: UserAvatar(
                                radius: 20,
                                imageUrl: photoUrl,
                                name: senderName,
                              ),
                              title: Text(senderName),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(
                                      Icons.check_circle,
                                      color: Colors.green,
                                    ),
                                    onPressed: () => firestoreService
                                        .acceptConnectionRequest(req),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.cancel,
                                      color: Colors.red,
                                    ),
                                    onPressed: () => firestoreService
                                        .rejectConnectionRequest(req),
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
