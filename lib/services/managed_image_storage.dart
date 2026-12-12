import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../utils/stable_id.dart';

class ManagedImageStorage {
  ManagedImageStorage({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> copyToManagedStorage(File source) async {
    if (!await source.exists()) {
      throw const FileSystemException(
        'The selected image is no longer available.',
      );
    }

    final root = await _directoryProvider();
    final imageDirectory = Directory(path.join(root.path, 'product_images'));
    await imageDirectory.create(recursive: true);

    final extension = path.extension(source.path).toLowerCase();
    final safeExtension = RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(extension)
        ? extension
        : '.img';
    final destination = File(
      path.join(imageDirectory.path, '${createStableId()}$safeExtension'),
    );
    final temporaryCopy = File('${destination.path}.part');

    try {
      await source.copy(temporaryCopy.path);
      return await temporaryCopy.rename(destination.path);
    } on FileSystemException catch (error) {
      try {
        if (await temporaryCopy.exists()) {
          await temporaryCopy.delete();
        }
      } on FileSystemException {
        // Preserve the original copy error for the user-facing message.
      }
      throw FileSystemException(
        'Could not safely save the selected image on this device. '
        'Check available storage and try again.',
        destination.path,
        error.osError,
      );
    }
  }
}
