import React from 'react'
import ReactDOM from 'react-dom/client'
import App from './App'
import DemoApp from './DemoApp'
import './style.css'

const Root = import.meta.env.VITE_DEMO_MODE === 'true' ? DemoApp : App

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode><Root /></React.StrictMode>
)
