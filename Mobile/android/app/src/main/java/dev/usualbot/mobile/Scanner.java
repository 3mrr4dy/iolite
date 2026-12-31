package dev.usualbot.mobile;

import android.app.Activity;
import com.google.android.gms.common.moduleinstall.ModuleInstall;
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest;
import com.google.mlkit.common.MlKitException;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.codescanner.GmsBarcodeScanner;
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions;
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning;

/**
 * Google's code scanner, which reads the code on the phone and needs no camera permission here. Its
 * auto-zoom stays off: Google collects more about each scan with it on.
 * Phones without Google Play services type the address instead.
 */
final class Scanner {
    interface Listener {
        void read(String text);

        void cancelled();

        void failed(int words);
    }

    private Scanner() {}

    /** Fetches the scanner ahead of the first tap: an app installed outside the Play Store lacks it. */
    static void prepare(Activity activity) {
        ModuleInstall.getClient(activity)
                .installModules(ModuleInstallRequest.newBuilder().addApi(client(activity)).build());
    }

    static void scan(Activity activity, Listener listener) {
        // Not the listeners tied to an activity: those end at onStop, which the scanner itself causes.
        client(activity).startScan()
                .addOnSuccessListener(code -> listener.read(code.getRawValue()))
                .addOnCanceledListener(listener::cancelled)
                .addOnFailureListener(error -> {
                    int code = error instanceof MlKitException ? ((MlKitException) error).getErrorCode() : 0;
                    switch (code) {
                        case MlKitException.CODE_SCANNER_CANCELLED:
                        case MlKitException.CODE_SCANNER_TASK_IN_PROGRESS:
                            listener.cancelled();
                            break;
                        case MlKitException.CODE_SCANNER_UNAVAILABLE:
                            prepare(activity);
                            listener.failed(R.string.scan_preparing);
                            break;
                        case MlKitException.CODE_SCANNER_CAMERA_PERMISSION_NOT_GRANTED:
                            listener.failed(R.string.scan_camera);
                            break;
                        default:
                            listener.failed(R.string.scan_unavailable);
                    }
                });
    }

    private static GmsBarcodeScanner client(Activity activity) {
        return GmsBarcodeScanning.getClient(activity, new GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                .build());
    }
}
