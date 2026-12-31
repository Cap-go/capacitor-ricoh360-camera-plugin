package java.ee.forgr.capacitor.ricoh.camera;

import android.content.Context;
import app.capgo.nativesurface.core.NativeSurfaceManager;
import app.capgo.nativesurface.core.NativeSurfaceProducerFactory;
import app.capgo.nativesurface.core.NativeSurfaceRegistry;
import app.capgo.nativesurface.plugin.CapacitorNativeSurfacePlugin;
import com.getcapacitor.Bridge;

final class Ricoh360SurfaceRegistration {

    private Ricoh360SurfaceRegistration() {}

    static void register(Context context, Bridge bridge) {
        // Apps turn this on with plugins.Ricoh360Camera.nativeSurface; they never register NativeSurface themselves.
        CapacitorNativeSurfacePlugin.ensureRegistered(bridge);
        Context appContext = context != null ? context.getApplicationContext() : null;
        if (appContext != null) {
            NativeSurfaceManager.setApplicationContext(appContext);
        }
        NativeSurfaceRegistry.registerProducer("ricoh360-preview", (NativeSurfaceProducerFactory) Ricoh360SurfaceProducer::new);
    }
}
