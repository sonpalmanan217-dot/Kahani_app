import { lazy, Suspense, type ReactNode } from 'react';
import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router-dom';
import { AuthProvider } from './auth/AuthContext';
import { useAuth } from './auth/authState';
import { Layout } from './components/Layout';
import { ToastProvider } from './components/Toast';
import { SkeletonRows } from './components/ui';
import Login from './pages/Login';

const Dashboard = lazy(() => import('./pages/Dashboard'));
const Genres = lazy(() => import('./pages/Genres'));
const SeriesList = lazy(() => import('./pages/SeriesList'));
const SeriesEdit = lazy(() => import('./pages/SeriesEdit'));
const EpisodesList = lazy(() => import('./pages/EpisodesList'));
const EpisodeEdit = lazy(() => import('./pages/EpisodeEdit'));
const ShortsList = lazy(() => import('./pages/ShortsList'));
const ShortEdit = lazy(() => import('./pages/ShortEdit'));
const Review = lazy(() => import('./pages/Review'));
const Users = lazy(() => import('./pages/Users'));
const Settings = lazy(() => import('./pages/Settings'));
const Analytics = lazy(() => import('./pages/Analytics'));

function RequireAdmin({ children }: { children: ReactNode }) {
  const { status } = useAuth();
  const loc = useLocation();
  if (status === 'loading')
    return (
      <div style={{ padding: 40 }}>
        <SkeletonRows rows={3} />
      </div>
    );
  if (status === 'out') return <Navigate to="/login" replace state={{ from: loc.pathname }} />;
  return <>{children}</>;
}

export default function App() {
  return (
    <BrowserRouter>
      <ToastProvider>
        <AuthProvider>
          <Suspense fallback={<SkeletonRows rows={4} />}>
            <Routes>
              <Route path="/login" element={<Login />} />
              <Route
                element={
                  <RequireAdmin>
                    <Layout />
                  </RequireAdmin>
                }
              >
                <Route index element={<Dashboard />} />
                <Route path="review" element={<Review />} />
                <Route path="analytics" element={<Analytics />} />
                <Route path="genres" element={<Genres />} />
                <Route path="series" element={<SeriesList />} />
                <Route path="series/:id" element={<SeriesEdit />} />
                <Route path="episodes" element={<EpisodesList />} />
                <Route path="episodes/:id" element={<EpisodeEdit />} />
                <Route path="shorts" element={<ShortsList />} />
                <Route path="shorts/:id" element={<ShortEdit />} />
                <Route path="users" element={<Users />} />
                <Route path="settings" element={<Settings />} />
                <Route path="*" element={<Navigate to="/" replace />} />
              </Route>
            </Routes>
          </Suspense>
        </AuthProvider>
      </ToastProvider>
    </BrowserRouter>
  );
}
