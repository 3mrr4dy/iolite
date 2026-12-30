package dev.usualbot.mobile;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.UUID;

/** Lends the camera app one private file to put a photo in, so it never lands in the gallery. */
public final class CaptureProvider extends ContentProvider {
    private static final long DAY = 24 * 60 * 60 * 1000L;

    static String authority(Context context) {
        return context.getPackageName() + ".capture";
    }

    static Uri newPhoto(Context context) throws IOException {
        File folder = folder(context);
        if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("No room for a photo");
        // The page reads a photo when the message goes, so earlier ones stay for a day.
        File[] old = folder.listFiles();
        if (old != null) {
            for (File file : old) {
                if (System.currentTimeMillis() - file.lastModified() > DAY) file.delete();
            }
        }
        File photo = new File(folder, UUID.randomUUID() + ".jpg");
        if (!photo.createNewFile()) throw new IOException("No room for a photo");
        return new Uri.Builder().scheme("content").authority(authority(context)).appendPath(photo.getName()).build();
    }

    /** Whether the camera wrote anything. */
    static boolean hasPhoto(Context context, Uri uri) {
        try {
            return file(context, uri).length() > 0;
        } catch (FileNotFoundException missing) {
            return false;
        }
    }

    private static File folder(Context context) {
        return new File(context.getCacheDir(), "photos");
    }

    private static File file(Context context, Uri uri) throws FileNotFoundException {
        String name = uri.getLastPathSegment();
        if (name == null || !name.matches("[0-9a-f-]{36}\\.jpg")) throw new FileNotFoundException();
        File file = new File(folder(context), name);
        if (!file.isFile()) throw new FileNotFoundException();
        return file;
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        return ParcelFileDescriptor.open(file(getContext(), uri), ParcelFileDescriptor.parseMode(mode));
    }

    @Override
    public String getType(Uri uri) {
        return "image/jpeg";
    }

    @Override
    public Cursor query(Uri uri, String[] columns, String selection, String[] arguments, String order) {
        if (columns == null) columns = new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        MatrixCursor cursor = new MatrixCursor(columns, 1);
        try {
            File file = file(getContext(), uri);
            MatrixCursor.RowBuilder row = cursor.newRow();
            for (String column : columns) {
                if (column.equals(OpenableColumns.DISPLAY_NAME)) row.add("Photo.jpg");
                else if (column.equals(OpenableColumns.SIZE)) row.add(file.length());
                else row.add(null);
            }
        } catch (FileNotFoundException missing) {
            // An empty cursor says so.
        }
        return cursor;
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        throw new UnsupportedOperationException();
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] arguments) {
        throw new UnsupportedOperationException();
    }

    @Override
    public int delete(Uri uri, String selection, String[] arguments) {
        throw new UnsupportedOperationException();
    }
}
